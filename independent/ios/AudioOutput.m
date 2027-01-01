// SPDX-License-Identifier: GPL-3.0-or-later
#ifdef H6_WITH_CARPLAY
#import "AudioOutput.h"
#import <AVFAudio/AVFAudio.h>
#include <netinet/tcp.h>
#include "CarLifeOutput/Command.h"
#include "CarLifeOutput/Media.h"
#include "LocalAudioClock.h"
#include "LocalAudioRoute.h"
#include "AudioSignal.h"

static double audioUptime(void) { return [NSProcessInfo processInfo].systemUptime; }
dispatch_queue_t h6AudioSessionQueue(void) {
    static dispatch_queue_t sessionQueue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sessionQueue = dispatch_queue_create("H6Link.audioSession", DISPATCH_QUEUE_SERIAL); });
    return sessionQueue;
}

@interface H6AudioOutput () {
    dispatch_queue_t queue;
    dispatch_source_t timer, wake;
    NSLock *lock;
    NSMutableArray *ingress;
    unsigned ingressBytes, pendingIngressDrops;
    BOOL accepting, cancelled;
    int requestedSocket, originalSocket, fd;
    BOOL requestedPlaying, playing, music, stopping, ticking;
    unsigned prebuffer;
    AudioMixer mixer;
    unsigned char scratch[MaxPCMBytes], pending[12 + AudioChunk];
    unsigned pendingSize, pendingOffset;
    double progress, lastInput, nextHealth;
    H6AudioStatistics stats, published;
    H6AudioSignal outputSignal;
    BOOL local, interrupted, sessionActivated;
    AVAudioEngine *engine;
    AVAudioPlayerNode *player;
    AVAudioFormat *localFormat;
    unsigned localQueued, renderGeneration;
    double retryLocal, localProgress, nextGraphRecovery;
    NSMutableArray *observers;
    NSMutableArray<AVAudioPCMBuffer *> *localBuffers;
    H6LocalRouteRecovery routeRecovery;
}
@end

@implementation H6AudioOutput
- (instancetype)init {
    return [self initLocal:NO];
}
- (instancetype)initForLocalPlayback {
    return [self initLocal:YES];
}
- (instancetype)initLocal:(BOOL)value {
    self = [super init];
    if (self) {
        fd = requestedSocket = -1;
        lock = [NSLock new]; ingress = [NSMutableArray new];
        local = value;
        queue = local ? h6AudioSessionQueue() : dispatch_queue_create("H6Link.audioOutput", DISPATCH_QUEUE_SERIAL);
        if (!local) dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0));
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        wake = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, queue);
        __weak H6AudioOutput *weakSelf = self;
        dispatch_source_set_event_handler(timer, ^{ @autoreleasepool { [weakSelf pump]; } });
        dispatch_source_set_event_handler(wake, ^{ @autoreleasepool { [weakSelf pump]; } });
        dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER, 5 * NSEC_PER_MSEC, NSEC_PER_MSEC);
        dispatch_resume(timer); dispatch_resume(wake);
    }
    return self;
}
- (void)log:(NSString *)message {
    void (^callback)(NSString *) = self.onLog;
    if (callback) dispatch_async(dispatch_get_main_queue(), ^{ callback(message); });
}
- (void)publish {
    stats.underruns = mixer.underruns;
    stats.rebases = mixer.rebases;
    stats.concealedMS = mixer.concealedFrames / (AudioRate / 1000);
    stats.trimmedMS = mixer.trimmedFrames / (AudioRate / 1000);
    stats.bufferedMS = (unsigned)(mixer.end - mixer.head) / (AudioRate / 1000) + localQueued * 20;
    stats.targetMS = audioTarget(&mixer) / (AudioRate / 1000);
    stats.maxArrivalGapMS = mixer.maxArrivalGap / (AudioRate / 1000);
    stats.inputFrames = mixer.inputFrames;
    [lock lock]; published = stats; [lock unlock];
}
- (H6AudioStatistics)snapshot {
    [lock lock]; H6AudioStatistics value = published; [lock unlock]; return value;
}
- (void)resetMixer {
    // Preserve cumulative counters across pauses and connection changes.
    unsigned underruns = mixer.underruns, rebases = mixer.rebases;
    unsigned concealed = mixer.concealedFrames, trimmed = mixer.trimmedFrames;
    memset(&mixer, 0, sizeof(mixer));
    mixer.steady = 1; mixer.adaptive = 1; mixer.prebufferFrames = prebuffer;
    mixer.underruns = underruns; mixer.rebases = rebases;
    mixer.concealedFrames = concealed; mixer.trimmedFrames = trimmed;
}
- (void)clearIngressAccepting:(BOOL)value {
    [lock lock]; accepting = value; [ingress removeAllObjects]; ingressBytes = 0; [lock unlock];
}
- (void)setTimerEnabled:(BOOL)value {
    if (value == ticking) return;
    ticking = value;
    dispatch_source_set_timer(timer, value ? DISPATCH_TIME_NOW : DISPATCH_TIME_FOREVER,
                              5 * NSEC_PER_MSEC, NSEC_PER_MSEC);
}
- (void)beginWithPrebufferFrames:(unsigned)frames {
    [self setSocket:-1 playing:NO];
    dispatch_sync(queue, ^{
        prebuffer = frames; memset(&mixer, 0, sizeof(mixer));
        memset(&outputSignal, 0, sizeof(outputSignal));
        memset(&stats, 0, sizeof(stats)); [self resetMixer];
        nextHealth = 0; [self publish];
    });
}
- (void)setSocket:(int)socket playing:(BOOL)value {
    if (local) return;
    if (socket == requestedSocket && value == requestedPlaying) return;
    requestedSocket = socket; requestedPlaying = value;
    // Only nonblocking I/O and bounded PCM work execute on this queue.
    dispatch_sync(queue, ^{
        [self clearIngressAccepting:NO];
        if (socket < 0 || fd < 0 || socket != self->originalSocket) {
            if (fd >= 0) close(fd);
            fd = socket >= 0 ? dup(socket) : -1;
            self->originalSocket = socket;
            pendingSize = pendingOffset = 0; music = stopping = NO;
            [self resetMixer];
            if (fd >= 0) {
                const int one = 1, buffer = 4 * AudioChunk;
                setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
                setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &buffer, sizeof(buffer));
                int actual = 0; socklen_t size = sizeof(actual);
                getsockopt(fd, SOL_SOCKET, SO_SNDBUF, &actual, &size);
                [self log:[NSString stringWithFormat:@"9240 独立音频队列已接入 · 预缓冲 %u ms · TCP 发送缓冲 %d 字节", prebuffer / (AudioRate / 1000), actual]];
            }
        }
        playing = value && fd >= 0;
        if (!playing) {
            [self resetMixer]; stopping = music;
            // Preserve a partially written frame through pause/stop.
            if (pendingSize && !pendingOffset) pendingSize = 0;
        }
        [lock lock]; accepting = playing; [lock unlock];
        [self setTimerEnabled:stopping || pendingSize || music];
        [self publish];
    });
}
- (void)appendPCM:(NSData *)packet {
    if (packet.length <= 16 || packet.length > MaxPCMBytes + 16) return;
    double now = audioUptime();
    [lock lock];
    BOOL queued = accepting;
    if (accepting) {
        // Bound handoff memory even if the worker is temporarily descheduled.
        while (ingress.count && (ingress.count >= 64 || ingressBytes + packet.length > 256 * 1024)) {
            NSArray *old = [ingress objectAtIndex:0];
            ingressBytes -= (unsigned)((NSData *)[old objectAtIndex:0]).length;
            [ingress removeObjectAtIndex:0]; pendingIngressDrops++;
        }
        [ingress addObject:@[packet, @(now)]]; ingressBytes += (unsigned)packet.length;
    }
    [lock unlock];
    if (queued) dispatch_source_merge_data(wake, 1);
}
- (void)queueKind:(unsigned)kind bytes:(const unsigned char *)bytes size:(unsigned)size {
    mediaHeader(pending, size, 0, kind);
    if (size) memcpy(pending + 12, bytes, size);
    pendingSize = size + 12; pendingOffset = 0; progress = audioUptime();
}
- (BOOL)flush {
    if (!pendingSize || fd < 0) return !pendingSize;
    unsigned before = pendingOffset;
    int failure = sendPart(fd, pending, pendingSize, &pendingOffset);
    double now = audioUptime();
    if (pendingOffset != before) progress = now;
    if (failure || now - progress > 3) {
        [self log:[NSString stringWithFormat:@"9240 音频写入失败或阻塞 %d", failure]];
        // Wake the main transport's recv; it closes the original connection.
        shutdown(fd, SHUT_RDWR); close(fd); fd = -1; playing = NO;
        pendingSize = pendingOffset = 0; music = stopping = NO;
        [self clearIngressAccepting:NO]; [self resetMixer];
        return NO;
    }
    if (pendingOffset < pendingSize) { stats.blocked++; return NO; }
    if (read32(pending + 8) == MusicData) {
        pcmWritten(&mixer, (FrameTime)(now * AudioRate));
        if (!stats.bytes) [self log:@"9240 首包 PCM 已写入，声音以车机为准"];
        stats.bytes += pendingSize - 12;
        h6SignalS16LE(&outputSignal, pending + 12, pendingSize - 12);
    }
    pendingSize = pendingOffset = 0;
    return YES;
}
- (void)pump {
    double now = audioUptime();
    [lock lock];
    NSArray *batch = ingress; ingress = [NSMutableArray new]; ingressBytes = 0;
    stats.ingressDrops += pendingIngressDrops; pendingIngressDrops = 0;
    [lock unlock];
    for (NSArray *entry in batch) {
        NSData *packet = [entry objectAtIndex:0];
        double age = now - [(NSNumber *)[entry objectAtIndex:1] doubleValue];
        if (!playing || stopping || age > .25) { stats.ingressDrops++; continue; }
        stats.received++;
        stats.ingressMS = (unsigned)(age * 1000);
        if (!mixPCM(&mixer, packet.bytes, (unsigned)packet.length, (FrameTime)(now * AudioRate), scratch)) {
            stats.mixDrops++; continue;
        }
        lastInput = now;
    }
    if (local) {
        [self pumpLocal:now];
    } else if ([self flush] && fd >= 0) {
        if (stopping || (music && now - lastInput > 1.5)) {
            [self queueKind:MusicStop bytes:0 size:0]; music = stopping = NO;
            [self resetMixer]; [self flush];
        } else if (playing) {
            if (!music && mixer.initialized) {
                [self queueKind:MusicInit bytes:musicFormat size:sizeof(musicFormat)];
                music = YES; [self flush];
            }
            if (!pendingSize && music) {
                FrameTime clock = (FrameTime)(now * AudioRate);
                if (mixer.deadline && clock > mixer.deadline) {
                    unsigned late = (unsigned)((clock - mixer.deadline) / (AudioRate / 1000));
                    if (late > stats.maxLateMS) stats.maxLateMS = late;
                }
                if (takePCM(&mixer, clock, scratch)) {
                    [self queueKind:MusicData bytes:scratch size:AudioChunk];
                    [self flush];
                }
            }
        }
    }
    [self publish];
    if (playing && stats.received && now >= nextHealth) {
        nextHealth = now + 5;
        [self log:[NSString stringWithFormat:@"音频状态 缓冲 %u ms · 交接 %u ms · 缺粮 %u 次 · 补静音 %u ms · 裁旧 %u ms · 交接丢弃 %u 包 · 混音拒绝 %u 包 · 写阻塞 %u 次 · 最迟 %u ms",
                   stats.bufferedMS, stats.ingressMS, stats.underruns, stats.concealedMS,
                   stats.trimmedMS, stats.ingressDrops, stats.mixDrops, stats.blocked, stats.maxLateMS]];
        [self log:[NSString stringWithFormat:@"音频时序 目标 %u ms · 最大到达间隔 %u ms · 输入 %llu 帧 · 本机渲染 %llu 字节 · 引擎恢复 %u 次",
                   stats.targetMS,stats.maxArrivalGapMS,stats.inputFrames,stats.renderedBytes,stats.graphRecoveries]];
        [self log:[NSString stringWithFormat:@"音频输出信号 %@ · 样本 %llu · 非零 %llu · 峰值 %.5f", local ? @"本机提交" : @"USB写出",
                   (unsigned long long)outputSignal.samples,(unsigned long long)outputSignal.nonzero,outputSignal.peak]];
    }
    [self setTimerEnabled:local ? (playing && !interrupted &&
        (mixer.deadline || mixer.end > mixer.head || localQueued)) :
        (playing && (music || mixer.initialized)) || stopping || pendingSize];
}
- (void)clearLocalGraph {
    renderGeneration++; localQueued = 0;
    [player stop]; [engine stop]; player = nil; engine = nil; localFormat = nil;
    localBuffers = nil;
}
- (BOOL)hasRemoteLocalRoute {
    for (AVAudioSessionPortDescription *port in [AVAudioSession sharedInstance].currentRoute.outputs)
        if ([port.portType isEqualToString:AVAudioSessionPortCarAudio] ||
            [port.portType isEqualToString:AVAudioSessionPortAirPlay]) return YES;
    return NO;
}
- (void)logLocalRoute {
    AVAudioSession *session=[AVAudioSession sharedInstance];
    NSMutableArray *ports=[NSMutableArray new];
    for (AVAudioSessionPortDescription *port in session.currentRoute.outputs) [ports addObject:port.portType];
    [self log:[NSString stringWithFormat:@"本机音频路由 %@ · 系统音量 %.2f · 输出 %.0f Hz · 类别 %@ · 混音 %d",[ports componentsJoinedByString:@","],session.outputVolume,session.sampleRate,session.category,(session.categoryOptions & AVAudioSessionCategoryOptionMixWithOthers)!=0]];
}
- (BOOL)ensureLocalRoute:(double)now {
    int action=h6LocalRouteStep(&routeRecovery,[self hasRemoteLocalRoute],now);
    if (action==H6LocalRouteReady) return YES;
    // Stop the previous graph before changing its hardware route. Invalidate
    // queued completions so they cannot refill the new graph with old buffers.
    if (engine) [self clearLocalGraph];
    if (action==H6LocalRouteLimit) [self log:@"本机输出仍指向 CarPlay/AirPlay，已暂停回送；请停止重连或选择耳机输出"];
    if (action!=H6LocalRouteTrySpeaker) return NO;
    NSError *error=nil;
    BOOL changed=[[AVAudioSession sharedInstance] overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:&error];
    [self log:[NSString stringWithFormat:@"本机输出误入 CarPlay/AirPlay，扬声器恢复 %u/3：%@",routeRecovery.attempts,changed ? @"请求已接受" : (error.localizedDescription ?: @"失败")]];
    [self logLocalRoute];
    return changed && ![self hasRemoteLocalRoute];
}
- (BOOL)prepareLocalGraph {
    if (engine) return YES;
    NSError *error = nil;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    // Establish a speaker-capable, mixable category BEFORE connecting CarPlay.
    // A later CarAudio takeover can then use the public speaker override without
    // a mid-song category switch. No input node, tap or microphone is opened.
    if (!sessionActivated && (![session setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeDefault
                     options:AVAudioSessionCategoryOptionMixWithOthers | AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetoothA2DP error:&error] ||
        ![session setActive:YES error:&error])) {
        [self log:[@"本机音频会话暂不可用：" stringByAppendingString:error.localizedDescription ?: @"未知错误"]];
        return NO;
    }
    sessionActivated = YES;
    if (![self ensureLocalRoute:audioUptime()]) return NO;
    AVAudioEngine *candidate = [AVAudioEngine new];
    if ([candidate.outputNode outputFormatForBus:0].sampleRate <= 0) return NO;
    AVAudioPlayerNode *node = [AVAudioPlayerNode new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:AudioRate channels:2];
    [candidate attachNode:node]; [candidate connect:node to:candidate.mainMixerNode format:format];
    if (![candidate startAndReturnError:&error]) {
        [candidate stop];
        [self log:[@"本机音频引擎启动失败：" stringByAppendingString:error.localizedDescription ?: @"未知错误"]];
        return NO;
    }
    localBuffers = [NSMutableArray new];
    for (unsigned i = 0; i < H6LocalAudioBuffers; i++) {
        AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:ChunkFrames];
        if (!buffer) { [candidate stop]; localBuffers = nil; return NO; }
        [localBuffers addObject:buffer];
    }
    engine = candidate; player = node; localFormat = format; localProgress=audioUptime();
    player.volume=1; engine.mainMixerNode.outputVolume=1;
    [self log:[NSString stringWithFormat:@"本机声音输出已启用 · 48 kHz 双声道 · 预缓冲 %u ms",prebuffer / 48]];
    [self logLocalRoute];
    return YES;
}
- (void)pumpLocal:(double)now {
    if (!playing || interrupted || now < retryLocal) return;
    if (engine && ![self ensureLocalRoute:now]) return;
    if (engine && localQueued && now-localProgress>.75 && now>=nextGraphRecovery) {
        stats.graphRecoveries++; nextGraphRecovery=now+2;
        [self log:@"本机音频渲染时钟停滞，重建输出引擎"];
        [self clearLocalGraph];
    }
    if (![self prepareLocalGraph]) { retryLocal = now + 2; return; }
    // The hardware completion clock paces local playback. Keep at most 60 ms
    // submitted, rather than scheduling each 20 ms buffer at its play deadline.
    // Reuse three buffers, and invalidate their completions when rebuilding.
    while (localQueued < H6LocalAudioBuffers && localBuffers.count) {
    if (!h6TakeLocalPCM(&mixer, (FrameTime)(now * AudioRate), localQueued, scratch)) break;
    h6SignalS16LE(&outputSignal, scratch, AudioChunk);
    AVAudioPCMBuffer *buffer = localBuffers.lastObject;
    [localBuffers removeLastObject];
    buffer.frameLength = ChunkFrames;
    for (unsigned i = 0; i < ChunkFrames; i++) for (unsigned ch = 0; ch < 2; ch++)
        buffer.floatChannelData[ch][i] = sample16(scratch + 4 * i + 2 * ch) / 32768.0f;
    if (!localQueued) localProgress=now;
    localQueued++; unsigned epoch = renderGeneration;
    __weak H6AudioOutput *weakSelf = self;
    // Render completion follows the engine clock. Device playback completion
    // includes route latency and can exhaust a three-buffer pool before recycling.
    [player scheduleBuffer:buffer completionCallbackType:AVAudioPlayerNodeCompletionDataRendered completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
        H6AudioOutput *output = weakSelf;
        if (!output) return;
        dispatch_async(output->queue, ^{
            if (epoch == output->renderGeneration && output->localQueued) {
                output->localQueued--;
                output->localProgress=audioUptime(); output->stats.renderedBytes+=AudioChunk;
                [output->localBuffers addObject:buffer];
                [output pump];
            }
        });
    }];
    stats.bytes += AudioChunk;
    }
    if (localQueued && !player.isPlaying) [player play];
}
- (void)localNotification:(NSNotification *)note {
    dispatch_async(queue, ^{
        if (!playing) return;
        if ([note.name isEqualToString:AVAudioEngineConfigurationChangeNotification] && note.object != engine) return;
        if ([note.name isEqualToString:AVAudioEngineConfigurationChangeNotification] && engine.running) return;
        if ([note.name isEqualToString:AVAudioSessionRouteChangeNotification]) {
            NSUInteger reason = [note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
            [self log:[NSString stringWithFormat:@"本机音频路由变化 reason=%lu · 引擎运行 %d",(unsigned long)reason,engine.running]];
            [self logLocalRoute];
            // A running engine can render successfully into our own CarAudio
            // route. Its completion watchdog cannot detect that silent loop.
            if ([self hasRemoteLocalRoute]) {
                [self clearLocalGraph]; retryLocal=0;
                [self pumpLocal:audioUptime()]; [self publish]; return;
            }
            if (reason == AVAudioSessionRouteChangeReasonCategoryChange || reason == AVAudioSessionRouteChangeReasonUnknown) return;
            // The engine adapts a live route itself. Rebuild only if it stops;
            // its configuration notification or render watchdog handles that.
            if (engine.running) return;
        }
        if ([note.name isEqualToString:AVAudioSessionMediaServicesWereResetNotification]) sessionActivated=NO;
        if ([note.name isEqualToString:AVAudioSessionInterruptionNotification]) {
            if ([note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan) {
                interrupted = YES; sessionActivated=NO;
                [self log:[NSString stringWithFormat:@"本机声音被系统中断 reason=%@，等待系统恢复",note.userInfo[AVAudioSessionInterruptionReasonKey] ?: @0]];
            } else {
                interrupted = !([note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue] & AVAudioSessionInterruptionOptionShouldResume);
                [self log:interrupted ? @"系统未允许恢复声音，请停止后重新连接" : @"系统允许恢复本机声音，重新缓冲"];
            }
        }
        [self clearLocalGraph]; [self resetMixer];
        [self clearIngressAccepting:!interrupted];
        retryLocal = 0;
        if (!interrupted) [self pumpLocal:audioUptime()];
        [self publish];
    });
}
- (void)startLocalWithPrebufferFrames:(unsigned)frames completion:(void (^)(void))completion {
    if (!local) return;
    dispatch_async(queue, ^{
        [lock lock]; BOOL stopped = cancelled; [lock unlock];
        if (stopped) return;
        if (playing) return;
        prebuffer = frames; memset(&mixer, 0, sizeof(mixer)); memset(&stats, 0, sizeof(stats));
        memset(&outputSignal, 0, sizeof(outputSignal));
        memset(&routeRecovery, 0, sizeof(routeRecovery));
        [self resetMixer]; nextHealth = retryLocal = nextGraphRecovery = 0; interrupted = NO; playing = YES;
        observers = [NSMutableArray new];
        __weak H6AudioOutput *weakSelf = self;
        for (NSString *name in @[AVAudioSessionInterruptionNotification, AVAudioSessionRouteChangeNotification,
                                 AVAudioSessionMediaServicesWereResetNotification, AVAudioEngineConfigurationChangeNotification]) {
            id token = [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                [weakSelf localNotification:note];
            }];
            [observers addObject:token];
        }
        [self clearIngressAccepting:YES]; [self pumpLocal:audioUptime()]; [self publish];
        dispatch_async(dispatch_get_main_queue(),completion);
    });
}
- (void)stop {
    if (!local) { [self setSocket:-1 playing:NO]; return; }
    [lock lock]; cancelled = YES; [lock unlock];
    [self clearIngressAccepting:NO];
    dispatch_async(queue, ^{
        playing = NO;
        for (id token in observers) [[NSNotificationCenter defaultCenter] removeObserver:token];
        observers = nil;
        [self clearLocalGraph]; [self resetMixer]; [self setTimerEnabled:NO]; [self publish];
        if (sessionActivated) [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:NULL];
        sessionActivated = NO;
    });
}
- (void)dealloc {
    dispatch_source_cancel(timer); dispatch_source_cancel(wake);
    for (id token in observers) [[NSNotificationCenter defaultCenter] removeObserver:token];
    [player stop]; [engine stop];
    if (fd >= 0) close(fd);
}
@end
#endif
