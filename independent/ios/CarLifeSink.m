#ifndef H6_WITH_CARPLAY
#include "LegacyCarLifeSink.inc"
#else
// SPDX-License-Identifier: GPL-3.0-or-later
#import "CarLifeSink.h"
#import "CarLifeOutput/USB.h"
#import "CarLifeInput.h"
#import "Version.h"
#import "Settings.h"
#import "HeadUnitInfo.h"
#import "CarLifeOutput/Media.h"

static double uptime(void) { return [NSProcessInfo processInfo].systemUptime; }

// Packets queued ahead of the car's 9240 writer. Twelve 20 ms chunks keep the
// pressure on the socket without letting the queue grow without bound.
static const unsigned AudioQueueLimit = 12;
// Consecutive dropped packets after which the mixer is rebuilt from scratch.
static const unsigned AudioStreakLimit = 24;

@interface H6CarLifeSink () {
    id<H6ProjectionSource> source;
    NSMutableArray *lines;
    NSString *status;
    NSDictionary *headUnit;
    BOOL headUnitCurrent;
    NSTimer *poll;
    BOOL enabled, oldIdle, foreground;
    double began, nextCheck, nextPublish, nextVideo, firstVideo, progress;
    struct sockaddr_in6 address;
    TCPChannel channels[ChannelCount];
    DNSServiceRef publication;
    CommandSession command;
    CommandFrame control;
    ControlEvent lastPoint;
    DecoderState decoder;
    VideoClock videoClock;
    // One scratch buffer is reused for every picture; only a larger frame grows it.
    NSMutableData *videoBuffer;
    unsigned pendingLength;
    unsigned offset, frames, beats, touches, sessions, skipped;
    NSMutableArray *audioPackets;
    NSMutableData *mixerStorage;
    unsigned audioOffset, audioBytes, audioDrops, audioUnderruns, audioRebases, audioStreak;
    unsigned prebufferFrames;
    unsigned char pcmScratch[MaxPCMBytes];
    BOOL music;
    double audioProgress, lastMusic;
    unsigned controlBytes, controlFrames, rejectedControls, headerLogs[ChannelCount];
}
- (void)registration:(DNSServiceRef)ref error:(int)error;
- (void)inputFrame:(const CommandFrame *)frame channel:(int)index complete:(BOOL)complete;
@end

typedef struct { void *sink; int channel; } H6InputContext;
static void inputReceived(void *opaque, const CommandFrame *frame, int complete) {
    H6InputContext *context = opaque;
    [(__bridge H6CarLifeSink *)context->sink inputFrame:frame channel:context->channel complete:complete];
}

static NSString *hexBytes(const unsigned char *bytes, unsigned length) {
    char text[3 * 64 + 1];
    const char *hex = "0123456789ABCDEF";
    if (length > 64) length = 64;
    for (unsigned i = 0; i < length; i++) {
        text[3*i] = hex[bytes[i] >> 4];
        text[3*i+1] = hex[bytes[i] & 15];
        text[3*i+2] = ' ';
    }
    text[length ? 3*length-1 : 0] = 0;
    return [NSString stringWithUTF8String:text];
}

static void registered(DNSServiceRef ref, DNSServiceFlags flags, DNSServiceErrorType error,
                       const char *name, const char *type, const char *domain, void *context) {
    [(__bridge H6CarLifeSink *)context registration:ref error:error];
}

@implementation H6CarLifeSink
- (instancetype)initWithSource:(id<H6ProjectionSource>)input {
    self = [super init];
    if (self) {
        source = input;
        lines = [NSMutableArray new];
        audioPackets = [NSMutableArray new];
        status = @"尚未连接";
        for (int i = 0; i < ChannelCount; i++) channels[i] = (TCPChannel){.listener=-1, .client=-1};
    }
    return self;
}
- (BOOL)running { return enabled; }
- (NSDictionary *)headUnit { return headUnit ?: [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"H6LastHeadUnit"] ?: @{}; }
- (NSDictionary *)dashboard {
    return @{@"status":status ?: @"", @"sourceStatus":[source.detail componentsSeparatedByString:@"\n"].firstObject ?: @"", @"usb":@([self connected]), @"frames":@(frames), @"audioBytes":@(audioBytes),
             @"touches":@(touches), @"currentDevice":@(headUnitCurrent), @"protocolReady":@(command.versionAccepted),
             @"resolution":command.format.width ? [NSString stringWithFormat:@"%u × %u · %u fps", command.format.width, command.format.height, command.fps] : @"等待车机协商"};
}
- (void)captureHeadUnit {
    H6HeadUnit parsed;
    if (!h6ParseHeadUnit(command.frame.payload, command.frame.length, &parsed)) { [self log:@"车机信息格式未识别，握手继续"]; return; }
    NSArray *names = @[@"",@"系统",@"主板",@"引导版本",@"品牌",@"CPU ABI",@"CPU ABI 2",@"设备代号",@"系统构建",@"",@"硬件",@"",@"",@"制造商",@"型号",@"产品",@"",@"版本代号",@"增量版本",@"系统版本",@"SDK",@"SDK 数值"];
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (unsigned i=1;i<names.count;i++) {
        if (!(parsed.present & (1U<<i)) || ![names[i] length]) continue;
        NSString *value = [[NSString alloc] initWithBytes:parsed.value[i] length:strlen(parsed.value[i]) encoding:NSUTF8StringEncoding];
        if (value.length) result[names[i]] = value;
    }
    result[@"读取时间"] = [[NSDate date] description];
    headUnit = [result copy]; headUnitCurrent = YES;
    [[NSUserDefaults standardUserDefaults] setObject:headUnit forKey:@"H6LastHeadUnit"];
    [self log:[NSString stringWithFormat:@"车机公开信息 %@",headUnit]];
}
- (void)noteLifecycle:(NSString *)message { if (enabled) [self log:message]; }
- (void)log:(NSString *)text {
    [H6Journal append:[NSString stringWithFormat:@"CarLife +%.2fs  %@",uptime()-began,text]];
    [lines addObject:[NSString stringWithFormat:@"+%.2fs  %@", uptime() - began, text]];
    while (lines.count > 180) [lines removeObjectAtIndex:0];
}
- (void)show:(NSString *)text { status = text; [self log:text]; }
- (int)connected {
    int count = 0;
    for (int i = 0; i < ChannelCount; i++) if (channels[i].client >= 0) count++;
    return count;
}
- (NSString *)summary {
    return [NSString stringWithFormat:@"%@\nUSB %d/6 · 会话 %u 次\n视频写入 %u 帧 · 心跳 %u 次\n触控 %u 条 · 无效视频 %u 包\n音频写入 %u 字节 · 丢弃 %u 包\n音频缓冲耗尽 %u 次 · 时钟调整 %u 次\n9340 接收 %u 字节 · %u 帧 · 未处理 %u 帧\n%@",
            status, [self connected], sessions, frames, beats, touches, skipped, audioBytes, audioDrops,
            audioUnderruns, audioRebases, controlBytes, controlFrames, rejectedControls, source.detail];
}
- (NSString *)diagnostics {
    return [NSString stringWithFormat:@"H6Link Independent " H6_VERSION @"\n输入 %@\n%@\n%@",
            source.name, [self.summary stringByAppendingFormat:@"\n车机信息 %@", self.headUnit], [lines componentsJoinedByString:@"\n"]];
}
- (void)resetVideoKeepingPartial:(BOOL)keep {
    // Finish partially transmitted packets before writing a new packet header.
    if (!keep || !offset) { pendingLength = 0; offset = 0; }
    decoder = (DecoderState){0};
    videoClock = (VideoClock){0};
    // The car only stopped pulling pictures; the CarPlay session stays paired so the
    // next VideoStart resumes instantly instead of repeating discovery, pairing and SETUP.
    [source discardMedia];
    nextVideo = 0;
}
- (void)closeChannel:(int)index {
    if (channels[index].client >= 0) close(channels[index].client);
    channels[index].client = -1;
    if (index == 0) {
        headUnitCurrent = NO;
        command = (CommandSession){0};
        foreground = 0;
        firstVideo = 0;
        lastPoint = (ControlEvent){0};
        // 7240 gone means CarLife itself is over, so the CarPlay session is released.
        [source stop];
        for (int i = 1; i < ChannelCount; i++) [self closeChannel:i];
        if (enabled) [self show:@"等待车机重新连接"];
    } else if (index == 1) {
        // The car dropped or reset its video port. Keep the CarPlay session and wait for
        // the next VideoStart instead of tearing the session down and re-pairing.
        command.playing = 0;
        [self resetVideoKeepingPartial:0];
    }
    else if (index == 2) {
        [audioPackets removeAllObjects]; audioOffset = 0; music = 0; mixerStorage = 0;
    }
    else if (index == 5) control = (CommandFrame){0};
}
- (void)stopTransport {
    if (publication) DNSServiceRefDeallocate(publication);
    publication = 0;
    [self closeChannel:0];
    for (int i = 0; i < ChannelCount; i++) {
        if (channels[i].listener >= 0) close(channels[i].listener);
        channels[i] = (TCPChannel){.listener=-1, .client=-1};
    }
    address = (struct sockaddr_in6){0};
    nextPublish = 0;
}
- (void)registration:(DNSServiceRef)ref error:(int)error {
    if (publication != ref) return;
    if (!error) { [self log:@"en4 Bonjour 注册成功"]; return; }
    if (publication) DNSServiceRefDeallocate(publication);
    publication = 0;
    nextPublish = uptime() + 4;
    [self show:[NSString stringWithFormat:@"Bonjour 错误 %d，请检查本地网络权限", error]];
}
- (void)publish {
    DNSServiceRef ref = 0;
    int error = DNSServiceRegister(&ref, kDNSServiceFlagsNoAutoRename, address.sin6_scope_id,
        ServiceName, ServiceType, "local.", 0, htons(TCPPorts[0]), sizeof(ServiceTXT)-1, ServiceTXT,
        registered, (__bridge void *)self);
    publication = ref;
    if (!error) error = DNSServiceSetDispatchQueue(ref, dispatch_get_main_queue());
    if (error) [self registration:ref error:error];
}
- (BOOL)flushCommands {
    while (command.next < command.queued) {
        Reply *reply = &command.replies[command.next];
        int error = sendPart(channels[0].client, reply->bytes, reply->size, &command.sentBytes);
        if (error) { [self log:[NSString stringWithFormat:@"7240 写入失败 %d", error]]; [self closeChannel:0]; return 0; }
        if (command.sentBytes < reply->size) return 0;
        if (reply->kind == VideoReady) command.initialized = command.format.width != 0;
        command.next++;
        command.sentBytes = 0;
    }
    command.next = command.queued = 0;
    return 1;
}
- (void)commandFrame {
    unsigned kind = command.frame.kind;
    VideoRequest request = {0};
    BOOL handled = handleCommand(&command, &request);
    if (kind == HeadUnitInfo && command.versionAccepted) [self captureHeadUnit];
    if (kind == VersionRequest || kind == VideoInit || kind == VideoPause || kind == VideoReset)
        [self resetVideoKeepingPartial:1];
    if (kind == VersionRequest) [self show:handled ? @"CarLife 1.0 已匹配" : @"CarLife 版本未匹配"];
    if (kind == VersionRequest && !handled)
        [self log:[NSString stringWithFormat:@"版本请求未匹配 · 长度 %u · 数据 %@",
            command.frame.length, command.frame.length <= sizeof(command.frame.payload) ?
            hexBytes(command.frame.payload, command.frame.length) : @"超过解析上限，已跳过"]];
    if (kind == VideoInit) [self show:[NSString stringWithFormat:@"视频 %u×%u %u fps · %@",
        request.width, request.height, request.fps, handled ? @"已匹配" : @"未匹配"]];
    if (kind == VideoStart && handled) { nextVideo = 0; [source start]; [self show:[NSString stringWithFormat:@"正在接入%@", source.name]]; }
    if (kind == VideoPause || kind == VideoReset || kind == VideoInit || kind == VersionRequest) [self finishMusic];
    if (kind == VideoPause) [self show:@"车机已暂停画面，保留 CarPlay 会话"];
    [self log:[NSString stringWithFormat:@"7240 0x%08X · %@", kind, handled ? @"已处理" : @"忽略"]];
}
- (void)controlFrame {
    ControlEvent event;
    controlFrames++;
    if (!command.versionAccepted || !parseControl(&control, &event, lastPoint)) {
        rejectedControls++;
        if (rejectedControls <= 8)
            [self log:[NSString stringWithFormat:@"9340 未处理 0x%08X · 长度 %u · %@ · 数据 %@",
                control.kind, control.length, command.versionAccepted ? @"格式未识别" : @"版本未匹配",
                control.length <= sizeof(control.payload) ? hexBytes(control.payload, control.length) : @"超过解析上限，已跳过"]];
        return;
    }
    if (control.kind == HardKey) {
        BOOL handled = [source hardKey:event.action];
        [self log:[NSString stringWithFormat:@"9340 按键 %u · %@", event.action,
            handled ? @"已提交 CarPlay 媒体按键" : @"未支持或会话未启动"]];
        return;
    }
    touches++;
    lastPoint = event;
    if (event.x > 1279) event.x = 1279;
    if (event.y > 719) event.y = 719;
    [source touchKind:control.kind action:event.action x:event.x y:event.y];
    if (touches == 1 || event.action == 1 || control.kind == TouchUp || control.kind == TouchClick)
        [self log:[NSString stringWithFormat:@"9340 0x%08X · %u · %u,%u", control.kind, event.action, event.x, event.y]];
}
- (void)inputFrame:(const CommandFrame *)frame channel:(int)index complete:(BOOL)complete {
    if (complete) {
        if (index == 0) [self commandFrame]; else [self controlFrame];
        return;
    }
    // Bound diagnostic output during drags while retaining the first raw headers.
    if (headerLogs[index]++ < 8)
        [self log:[NSString stringWithFormat:@"%u 报文头 %@ · 0x%08X · 长度 %u",
            TCPPorts[index], hexBytes(frame->header, 8), frame->kind, frame->length]];
}
- (void)serviceChannel:(int)index now:(double)now {
    TCPChannel *channel = &channels[index];
    if (channel->listener < 0) {
        if (now < channel->retryAfter) return;
        int failure = 0;
        channel->listener = openTCPListener(address, TCPPorts[index], &failure);
        if (channel->listener < 0) {
            channel->retryAfter = now + 3;
            [self log:[NSString stringWithFormat:@"%u 监听失败 %d", TCPPorts[index], failure]];
            return;
        }
    }
    if (channel->client < 0) {
        int client = accept(channel->listener, 0, 0);
        if (client < 0) return;
        const int one = 1;
        if (fcntl(client, F_SETFL, O_NONBLOCK) < 0 || setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)) < 0) {
            close(client); return;
        }
        channel->client = client;
        if (index == 0) sessions++;
        [self log:[NSString stringWithFormat:@"en4 TCP %u 接入", TCPPorts[index]]];
    }
    if (index == 0 && ![self flushCommands]) return;
    unsigned char bytes[ReadSize];
    long n = recv(channel->client, bytes, sizeof(bytes), MSG_DONTWAIT);
    if (!n || (n < 0 && errno != EAGAIN && errno != EINTR)) {
        [self log:[NSString stringWithFormat:@"%u 断开 · %d", TCPPorts[index], n < 0 ? errno : 0]];
        [self closeChannel:index];
        return;
    }
    if (index != 0 && index != 5) return;
    if (n <= 0) return;
    if (index == 5) controlBytes += (unsigned)n;
    CommandFrame *frame = index == 0 ? &command.frame : &control;
    H6InputContext context = {(__bridge void *)self, index};
    h6FeedInput(frame, bytes, (unsigned)n, inputReceived, &context);
    if (index == 0) [self flushCommands];
}
// Pictures arrive 20 times a second; allocating and zeroing a fresh two-times-frame
// buffer each time was a steady multi-megabyte-per-second memset on the main thread.
- (NSMutableData *)videoScratchFor:(unsigned)needed {
    if (videoBuffer.length >= needed) return videoBuffer;
    unsigned capacity = needed + (needed >> 2);
    videoBuffer = [NSMutableData dataWithLength:capacity];
    return videoBuffer;
}
- (void)flushVideo {
    if (!pendingLength || channels[1].client < 0) return;
    unsigned before = offset;
    int error = sendPart(channels[1].client, videoBuffer.bytes, pendingLength, &offset);
    if (offset != before) progress = uptime();
    if (error || uptime() - progress > 3) {
        [self log:[NSString stringWithFormat:@"8240 写入失败或阻塞 %d", error]];
        [self closeChannel:1];
        return;
    }
    if (offset != pendingLength) return;
    unsigned kind = read32((const unsigned char *)videoBuffer.bytes + 8);
    videoPacketWritten(&videoClock, uptime(), kind);
    if (kind == VideoData) {
        frames++;
        if (!firstVideo) { firstVideo = uptime(); [self show:@"8240 首帧已写入，显示结果以车机为准"]; }
    } else beats++;
    pendingLength = 0;
    offset = 0;
}
- (void)videoAt:(double)now {
    [self flushVideo];
    if (pendingLength || channels[1].client < 0 || !command.initialized || !command.playing) return;
    if (source.ready && now >= nextVideo) {
        NSData *unit = [source nextVideo];
        unsigned fps = command.fps ? command.fps : 30;
        if (source.maxFPS && fps > source.maxFPS) fps = source.maxFPS;
        nextVideo = (nextVideo && now - nextVideo < .1 ? nextVideo : now) + 1.0 / fps;
        if (unit && unit.length <= MaxVideo) {
            unsigned needed = 12 + 2 * (unsigned)unit.length + 2 * (ParameterLimit + 4);
            NSMutableData *scratch = [self videoScratchFor:needed];
            unsigned size = convertVideo(&decoder, unit.bytes, (unsigned)unit.length,
                                         (unsigned char *)scratch.mutableBytes + 12);
            if (size) {
                mediaHeader(scratch.mutableBytes, size, (unsigned)((now-began)*1000), VideoData);
                pendingLength = size + 12;
                progress = now;
                [self flushVideo];
            } else { pendingLength = 0; if (decoder.result == VideoMalformed) skipped++; }
        }
    }
    if (!pendingLength && needsHeartbeat(&videoClock, now, command.playing, 0)) {
        NSMutableData *scratch = [self videoScratchFor:12];
        mediaHeader(scratch.mutableBytes, 0, 0, VideoHeartbeat);
        pendingLength = 12;
        progress = now;
        [self flushVideo];
    }
}
- (void)dropOldestAudio {
    if (audioPackets.count < AudioQueueLimit) return;
    // Never drop the packet that opens the stream, and never splice a half written one.
    NSData *head = [audioPackets objectAtIndex:0];
    NSUInteger victim = audioOffset || read32((const unsigned char *)head.bytes + 8) != MusicData ? 1 : 0;
    if (audioPackets.count <= victim) { audioDrops++; return; }
    [audioPackets removeObjectAtIndex:victim];
    audioDrops++;
}
- (void)queueMusic:(unsigned)kind bytes:(const unsigned char *)bytes size:(unsigned)size {
    if (kind == MusicData) [self dropOldestAudio];
    NSMutableData *packet = [NSMutableData dataWithLength:12 + size];
    mediaHeader(packet.mutableBytes, size, 0, kind);
    if (size) memcpy((unsigned char *)packet.mutableBytes + 12, bytes, size);
    if (!audioPackets.count) audioProgress = uptime();
    [audioPackets addObject:packet];
}
- (void)finishMusic {
    if (music && channels[2].client >= 0) [self queueMusic:MusicStop bytes:0 size:0];
    music = 0; mixerStorage = 0;
}
- (void)flushAudio {
    while (audioPackets.count && channels[2].client >= 0) {
        NSData *packet = [audioPackets objectAtIndex:0];
        unsigned before = audioOffset;
        int error = sendPart(channels[2].client, packet.bytes, (unsigned)packet.length, &audioOffset);
        if (audioOffset != before) audioProgress = uptime();
        if (error || uptime() - audioProgress > 3) {
            [self log:[NSString stringWithFormat:@"9240 写入失败或阻塞 %d", error]];
            [self closeChannel:2]; return;
        }
        if (audioOffset < packet.length) return;
        if (read32((const unsigned char *)packet.bytes + 8) == MusicData) {
            if (!audioBytes) [self log:@"9240 首包 PCM 已写入，声音以车机为准"];
            audioBytes += (unsigned)packet.length - 12;
        }
        audioOffset = 0; [audioPackets removeObjectAtIndex:0];
        audioProgress = uptime();
    }
}
- (void)audioAt:(double)now {
    [self flushAudio];
    // Drain stale source PCM even when the car has not opened its music port.
    for (unsigned i = 0; i < 32; i++) {
        NSData *packet = [source nextAudio];
        if (!packet) break;
        if (channels[2].client < 0 || !command.initialized || !command.playing) continue;
        if (!mixerStorage) {
            mixerStorage = [NSMutableData dataWithLength:sizeof(AudioMixer)];
            ((AudioMixer *)mixerStorage.mutableBytes)->prebufferFrames = prebufferFrames;
        }
        if (!mixPCM(mixerStorage.mutableBytes, packet.bytes, (unsigned)packet.length,
                    (FrameTime)(now * AudioRate), pcmScratch)) {
            // Overflow or a stream the mixer cannot place: keep the existing timeline and
            // only rebuild after a long run of failures. Restarting the prebuffer on every
            // dropped packet used to cut the sound instead of skipping one chunk.
            audioDrops++;
            if (++audioStreak >= AudioStreakLimit) { mixerStorage = 0; audioStreak = 0; }
            continue;
        }
        audioStreak = 0;
        if (!music) {
            [self queueMusic:MusicInit bytes:musicFormat size:sizeof(musicFormat)]; music = 1;
        }
        lastMusic = now;
    }
    // A rebuilt mixer leaves nothing to drain until the next packet arrives.
    if (music && mixerStorage) {
        AudioMixer *mixer = mixerStorage.mutableBytes;
        unsigned oldUnderruns = mixer->underruns, oldRebases = mixer->rebases;
        while (takePCM(mixerStorage.mutableBytes, (FrameTime)(now * AudioRate), pcmScratch)) {
            [self queueMusic:MusicData bytes:pcmScratch size:AudioChunk];
        }
        audioUnderruns += mixer->underruns - oldUnderruns;
        audioRebases += mixer->rebases - oldRebases;
        if (now - lastMusic > 1.5) [self finishMusic];
    }
    [self flushAudio];
}
- (void)tick:(NSTimer *)timer {
    if (!enabled) return;
    double now = uptime();
    if (now >= nextCheck) {
        // The link-local address only changes when en4 comes up or goes away; a full
        // getifaddrs walk four times a second was pure overhead on the main thread.
        nextCheck = now + 1;
        struct sockaddr_in6 current = {0};
        if (en4Addresses(&current) >= 0 && (current.sin6_scope_id != address.sin6_scope_id ||
            memcmp(&current.sin6_addr, &address.sin6_addr, sizeof(address.sin6_addr)))) {
            [self stopTransport];
            address = current;
            [self show:address.sin6_scope_id ? @"USB 网络已就绪，等待车机" : @"等待 USB 网络"];
        }
    }
    if (!address.sin6_scope_id) return;
    BOOL listenersReady = 1;
    for (int i = 0; i < ChannelCount; i++) {
        [self serviceChannel:i now:now];
        if (channels[i].listener < 0) listenersReady = 0;
    }
    if (listenersReady && !publication && now >= nextPublish) [self publish];
    [self videoAt:now];
    [self audioAt:now];
    if (firstVideo && !foreground && !command.queued && now-firstVideo >= 5 && channels[0].client >= 0) {
        queueReply(&command, Foreground, 0, 0);
        foreground = 1;
    }
}
- (void)start {
    if (enabled) return;
    [H6Journal begin];
    headUnitCurrent = NO;
    began = uptime();
    [H6Journal append:[H6Settings summary]];
    lines = [NSMutableArray new];
    if (!source.ready) { [self show:source.detail]; return; }
    frames = beats = touches = sessions = skipped = 0;
    audioBytes = audioDrops = audioOffset = audioUnderruns = audioRebases = audioStreak = 0;
    music = 0; mixerStorage = 0; [audioPackets removeAllObjects];
    // The prebuffer setting is read once per session; twelve packets of 20 ms stay
    // below the socket writer's tolerance either way.
    prebufferFrames = (unsigned)[H6Settings integer:@"H6AudioBuffer"] * (AudioRate / 1000);
    controlBytes = controlFrames = rejectedControls = 0;
    memset(headerLogs, 0, sizeof(headerLogs));
    firstVideo = nextCheck = nextVideo = 0;
    pendingLength = offset = 0;
    oldIdle = [UIApplication sharedApplication].idleTimerDisabled;
    [UIApplication sharedApplication].idleTimerDisabled = [H6Settings integer:@"H6KeepAwake"] != 0;
    enabled = 1;
    [self show:@"等待 USB 网络，请在车机打开 CarLife"];
    // 60 Hz leaves 16.7 ms granularity for 20 ms audio chunks and 50 ms video pacing,
    // and halves the accept/recv/send syscalls the main thread has to issue.
    poll = [NSTimer scheduledTimerWithTimeInterval:1.0/60 target:self selector:@selector(tick:) userInfo:0 repeats:1];
    [[NSRunLoop mainRunLoop] addTimer:poll forMode:NSRunLoopCommonModes];
}
- (void)stop {
    if (!enabled) return;
    [source stop];
    [self finishMusic]; [self flushAudio];
    enabled = 0;
    [poll invalidate];
    poll = 0;
    [self stopTransport];
    [UIApplication sharedApplication].idleTimerDisabled = oldIdle;
    [self show:@"已停止连接"];
}
@end

#endif
