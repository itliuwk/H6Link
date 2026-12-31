// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#define MSG_DONTWAIT 0x80
static int blockOnce = 1;
static long send(int fd, const unsigned char *data, unsigned size, int flags) {
    assert(fd == 7 && flags == MSG_DONTWAIT && data[0] == 8 - size);
    if (size == 8) return 3;
    if (size == 5 && blockOnce) {
        blockOnce = 0;
        errno = EAGAIN;
        return -1;
    }
    return size;
}
#include "CarLifeOutput/Command.h"
#include "CarLifeOutput/Media.h"
#include "independent/ios/CarLifeInput.h"
#include "independent/ios/VideoRecovery.h"
#include "independent/ios/HeadUnitInfo.h"
#include "independent/ios/MediaKeys.h"

static void video_recovery(void) {
    int transient[] = {-12903, -12911, -12912, -12913, -12915, -17690, -17691};
    for (unsigned i = 0; i < sizeof(transient) / sizeof(*transient); i++) {
        H6VideoRecoveryPolicy policy = {0};
        assert(h6VideoRecoveryError(&policy, transient[i], 20) == H6VideoRetry);
        assert(!h6VideoRecoveryReady(&policy, 20.24));
        assert(h6VideoRecoveryReady(&policy, 20.25));
        assert(h6VideoRecoveryError(&policy, transient[i], 21) == H6VideoRetry);
        assert(!h6VideoRecoveryReady(&policy, 21.49));
        assert(h6VideoRecoveryReady(&policy, 21.5));
        assert(h6VideoRecoveryError(&policy, transient[i], 22) == H6VideoRetry);
        assert(!h6VideoRecoveryReady(&policy, 22.99));
        assert(h6VideoRecoveryReady(&policy, 23));
        assert(h6VideoRecoveryError(&policy, transient[i], 24) == H6VideoRestartSession);
        assert(!h6VideoRecoveryReady(&policy, 100));
        assert(h6VideoRecoveryForeground(&policy));
        assert(h6VideoRecoveryReady(&policy, 100) && !policy.attempts && !policy.background);
        policy.background = 1;
        for (unsigned j = 0; j < 3; j++) assert(h6VideoRecoveryError(&policy, transient[i], 30 + j) == H6VideoRetry);
        assert(h6VideoRecoveryError(&policy, transient[i], 33) == H6VideoWaitForeground);
        assert(h6VideoRecoveryForeground(&policy));
        assert(h6VideoRecoveryError(&policy, transient[i], 40) == H6VideoRetry);
        assert(h6VideoRecoveryError(&policy, transient[i], 51) == H6VideoRetry && policy.attempts == 1);
    }
    H6VideoRecoveryPolicy policy = {0};
    int terminal[] = {-12909, -12910, -12902, -12210, -12211, -1};
    for (unsigned i = 0; i < sizeof(terminal) / sizeof(*terminal); i++) {
        assert(h6VideoRecoveryError(&policy, terminal[i], 10) == H6VideoFatal);
        assert(!policy.attempts);
    }
    assert(!h6VideoRecoveryForeground(&policy));
    puts("PASS: video resource errors, retry backoff, retry limit, background wait and foreground recovery");
}

static CommandFrame parse(unsigned kind, const unsigned char *data, unsigned n) {
    CommandFrame f = {0};
    unsigned char header[8];
    write32(header, n << 16);
    write32(header + 4, kind);
    for (unsigned i = 0; i < n + 8; i++) {
        int done = appendCommandByte(&f, i < 8 ? header[i] : data[i - 8]);
        assert(done == (i == n + 7));
    }
    return f;
}

typedef struct {
    unsigned headers, complete, valid, rejected, releases;
    unsigned char metadata[2];
    ControlEvent previous;
} InputTest;

static void received(void *opaque, const CommandFrame *frame, int complete) {
    InputTest *test = opaque;
    if (!complete) {
        test->headers++;
        test->metadata[0] = frame->header[2];
        test->metadata[1] = frame->header[3];
        return;
    }
    test->complete++;
    ControlEvent event;
    if (!parseControl(frame, &event, test->previous)) { test->rejected++; return; }
    test->valid++;
    test->previous = event;
    if ((frame->kind == TouchAction && event.action == 1) || frame->kind == TouchUp) test->releases++;
}

static void input_stream(void) {
    // Synthetic nonzero metadata exercises the regression, without assuming its meaning.
    const unsigned char stream[] = {
        0,8,0,1, 0,6,128,1, 8,0,16,206,4,24,244,2,
        0,2,1,0, 0,6,128,1, 8,1,
        0,6,255,255, 0,6,128,2, 8,140,1,16,172,2,
        0,6,0,2, 0,6,128,3, 8,140,1,16,172,2
    };
    for (unsigned split = 0; split <= sizeof(stream); split++) {
        CommandFrame frame = {0};
        InputTest test = {0};
        h6FeedInput(&frame, stream, split, received, &test);
        h6FeedInput(&frame, stream + split, sizeof(stream) - split, received, &test);
        assert(!frame.used && test.headers == 4 && test.complete == 4);
        assert(test.valid == 4 && !test.rejected && test.releases == 2);
        assert(test.previous.x == 140 && test.previous.y == 300);
        assert(!test.metadata[0] && test.metadata[1] == 2);
    }
    CommandFrame frame = {0};
    InputTest test = {0};
    for (unsigned i = 0; i < sizeof(stream); i++) h6FeedInput(&frame, stream + i, 1, received, &test);
    assert(test.valid == 4 && test.releases == 2 && !frame.used);

    // Oversize and malformed payloads are drained, keeping the following frame aligned.
    unsigned char oversized[8 + 4097] = {16,1,0,9, 0,6,128,1};
    const unsigned char malformed[] = {0,2,0,10, 0,6,128,1, 8,128};
    h6FeedInput(&frame, oversized, sizeof(oversized), received, &test);
    h6FeedInput(&frame, malformed, sizeof(malformed), received, &test);
    h6FeedInput(&frame, stream, sizeof(stream), received, &test);
    assert(test.rejected == 2 && test.valid == 8 && test.complete == 10 && !frame.used);

    const unsigned char version[] = {8,1,16,0};
    frame = parse(VersionRequest, version, sizeof(version));
    assert(isVersion10(&frame));
    frame.header[3] = 1;
    assert(isVersion10(&frame));
    puts("PASS: iOS input receive loop, opaque header bytes, all TCP split boundaries, coalesced frames, bounded payloads");
}

typedef struct {
    CommandSession session;
    VideoRequest request;
    unsigned headers, complete, handled;
} CommandInputTest;

static void command_received(void *opaque, const CommandFrame *frame, int complete) {
    CommandInputTest *test = opaque;
    assert(frame->header[2] == 7 && frame->header[3] == 8);
    if (!complete) { test->headers++; return; }
    test->complete++;
    test->session.frame = *frame;
    test->handled += handleCommand(&test->session, &test->request) != 0;
}

static unsigned command_packet(unsigned char *out, unsigned kind, const unsigned char *data, unsigned length) {
    write32(out, length << 16);
    out[2] = 7;
    out[3] = 8;
    write32(out + 4, kind);
    if (length) memcpy(out + 8, data, length);
    return 8 + length;
}

static void command_metadata_handshake(void) {
    // Header metadata matches the user's 0.3.7 log. Payloads are synthetic,
    // using the previously supported version and video fields, not captured bytes.
    const unsigned char version[] = {8,1,16,0};
    const unsigned char config[] = {8,128,10,16,208,5,24,30};
    const unsigned char info[56] = {0}, stats[49] = {0};
    unsigned char stream[256];
    unsigned size = command_packet(stream, VersionRequest, version, sizeof(version));
    size += command_packet(stream + size, HeadUnitInfo, info, sizeof(info));
    size += command_packet(stream + size, Statistics, stats, sizeof(stats));
    size += command_packet(stream + size, VideoInit, config, sizeof(config));
    size += command_packet(stream + size, VideoStart, NULL, 0);
    for (unsigned split = 0; split <= size + 1; split++) {
        CommandFrame frame = {0};
        CommandInputTest test = {0};
        if (split <= size) {
            h6FeedInput(&frame, stream, split, command_received, &test);
            h6FeedInput(&frame, stream + split, size - split, command_received, &test);
        } else {
            for (unsigned i = 0; i < size; i++)
                h6FeedInput(&frame, stream + i, 1, command_received, &test);
        }
        assert(!frame.used && test.headers == 5 && test.complete == 5 && test.handled == 4);
        assert(test.session.versionAccepted && test.session.playing && test.session.queued == 3);
        assert(test.session.format.width == 1280 && test.session.format.height == 720 && test.session.fps == 30);
        assert(test.request.width == 1280 && test.request.height == 720);
        assert(test.session.replies[0].kind == VersionMatch && test.session.replies[0].size == 10);
        assert(!memcmp(test.session.replies[0].bytes, (unsigned char[]){0,2,0,0,0,1,0,2,8,1}, 10));
        assert(test.session.replies[1].kind == MobileInfo && test.session.replies[2].kind == VideoReady);
        assert(!memcmp(test.session.replies[2].bytes + 8, config, sizeof(config)));
    }
    CommandFrame valid = parse(VersionRequest, version, sizeof(version));
    for (unsigned metadata = 0; metadata <= 65535; metadata++) {
        valid.header[2] = metadata >> 8;
        valid.header[3] = metadata;
        assert(isVersion10(&valid));
    }
    // Field 1 is the protocol version; its value must stay 1.
    for (unsigned byte = 0; byte < 256; byte++) {
        CommandFrame bad = valid;
        bad.payload[1] = byte;
        assert(isVersion10(&bad) == (byte == 1));
    }
    // Optional trailing fields of any wire type are tolerated.
    CommandFrame extra = parse(VersionRequest, (unsigned char[]){8,1,16,0,24,1}, 6);
    assert(isVersion10(&extra));
    CommandFrame text = parse(VersionRequest, (unsigned char[]){8,1,16,0,34,3,97,98,99}, 9);
    assert(isVersion10(&text));
    CommandFrame wide = parse(VersionRequest, (unsigned char[]){8,1,16,0,41,1,2,3,4,5,6,7,8}, 13);
    assert(isVersion10(&wide));
    // A missing version field, a broken tag or a truncated payload is rejected.
    CommandFrame missing = parse(VersionRequest, (unsigned char[]){16,0}, 2);
    assert(!isVersion10(&missing));
    CommandFrame broken = parse(VersionRequest, (unsigned char[]){8,1,16}, 3);
    assert(!isVersion10(&broken));
    CommandFrame empty = parse(VersionRequest, NULL, 0);
    assert(!isVersion10(&empty));
    CommandFrame wrong = parse(VersionRequest, (unsigned char[]){8,2,16,0}, 4);
    assert(!isVersion10(&wrong));
    valid.kind = VideoInit;
    assert(!isVersion10(&valid));
    // A rejected version still closes the version gate and stops old playback.
    CommandSession rejected = {.versionAccepted = 1, .playing = 1, .format = {1280,720,30}};
    VideoRequest request = {0};
    rejected.frame = parse(VersionRequest, (unsigned char[]){8,2,16,0}, 4);
    assert(!handleCommand(&rejected, &request) && !rejected.versionAccepted && !rejected.playing);
    assert(!rejected.format.width && !rejected.queued);
    rejected.frame = parse(VideoInit, config, sizeof(config));
    assert(!handleCommand(&rejected, &request) && !rejected.queued);
    puts("PASS: command handshake with 07 08 metadata, all TCP splits, bytewise/coalesced input, 65536 metadata values and version field validation");
}

static void h6_device_header(void) {
    // The 8-byte header and decoded coordinates come from the user's 0.2.1 log.
    // Payload bytes are re-encoded from those fields, not a raw packet capture.
    const unsigned char stream[] = {
        0,8,7,8, 0,6,128,1, 8,0,16,152,5,24,128,2,
        0,8,7,8, 0,6,128,1, 8,1,16,152,5,24,128,2
    };
    for (unsigned split = 0; split <= sizeof(stream); split++) {
        CommandFrame frame = {0};
        InputTest test = {0};
        h6FeedInput(&frame, stream, split, received, &test);
        h6FeedInput(&frame, stream + split, sizeof(stream) - split, received, &test);
        assert(!frame.used && test.headers == 2 && test.complete == 2);
        assert(test.valid == 2 && !test.rejected && test.releases == 1);
        assert(test.metadata[0] == 7 && test.metadata[1] == 8);
        assert(test.previous.action == 1 && test.previous.x == 664 && test.previous.y == 256);
    }
    puts("PASS: user-confirmed H6 touch header 00 08 07 08 00 06 80 01");
}

static void handshake(void) {
    CommandSession session = {0};
    VideoRequest request = {0};
    const unsigned char version[] = {8,1,16,0};
    const unsigned char config[] = {8,128,10,16,208,5,24,30};
    session.frame = parse(VersionRequest, version, 4);
    assert(handleCommand(&session, &request));
    session.frame = parse(HeadUnitInfo, NULL, 0);
    assert(handleCommand(&session, &request));
    session.frame = parse(VideoInit, config, 8);
    assert(handleCommand(&session, &request));
    assert(session.queued == 3 && session.replies[0].size == 10 && session.replies[1].size == 35);
    assert(session.replies[2].size == 16 && !memcmp(session.replies[2].bytes + 8, config, 8));
    session.frame = parse(VideoStart, NULL, 0);
    assert(handleCommand(&session, &request) && session.playing);
    session.frame = parse(VideoPause, NULL, 0);
    assert(handleCommand(&session, &request) && !session.playing);
    const unsigned char touch[] = {8,0,16,206,4,24,244,2};
    CommandFrame down = parse(TouchAction, touch, 8);
    ControlEvent event = {0};
    assert(parseControl(&down, &event, event) && event.x == 590 && event.y == 372);
    CommandFrame up = parse(TouchAction, version, 2);
    assert(parseControl(&up, &event, event) && event.action == 1 && event.x == 590 && event.y == 372);
    const unsigned char bytes[] = {0,1,2,3,4,5,6,7};
    unsigned offset = 0;
    assert(!sendPart(7, bytes, 8, &offset) && offset == 3);
    assert(!sendPart(7, bytes, 8, &offset) && offset == 3);
    assert(!sendPart(7, bytes, 8, &offset) && offset == sizeof(bytes));
}

static unsigned char dest[2 * MaxVideo + 2 * (ParameterLimit + 4)];
static void video(void) {
    DecoderState decoder = {0};
    const unsigned char idr[] = {0,0,0,1,103,66,0,0,1,104,22,0,0,0,1,101,127,0,0,1,101,99};
    const unsigned char p[] = {0,0,1,65,5};
    assert(!convertVideo(&decoder, p, sizeof(p), dest));
    assert(decoder.result == VideoNeedsIDR);
    assert(convertVideo(&decoder, idr, sizeof(idr), dest) == 24);
    assert(decoder.result == VideoKeyframe);
    for (int i = 0; i < 24; i += 6) assert(read32(dest + i) == 1);
    assert(convertVideo(&decoder, p, sizeof(p), dest) == 6);
    assert(decoder.result == VideoDelta);

    // A malformed tail must not replace the last usable parameter sets.
    const unsigned char broken[] = {0,0,1,103,88,0,0,1,101,127,0,0,1,193,5};
    assert(!convertVideo(&decoder, broken, sizeof(broken), dest));
    assert(decoder.result == VideoMalformed && !decoder.started && decoder.sps.data[1] == 66);
    assert(!convertVideo(&decoder, p, sizeof(p), dest));
    assert(convertVideo(&decoder, idr + 11, 6, dest) == 18 && dest[5] == 66);

    // Repeated configuration is harmless. Changed configuration requires a fresh IDR.
    assert(!convertVideo(&decoder, idr, 11, dest));
    assert(decoder.started && decoder.result == VideoMetadata);
    assert(!convertVideo(&decoder, broken, 5, dest));
    assert(!decoder.started && decoder.result == VideoMetadata);
    assert(!convertVideo(&decoder, p, sizeof(p), dest));
    assert(convertVideo(&decoder, idr + 11, 6, dest) == 18 && dest[5] == 88);
    const unsigned char mixed[] = {0,0,1,101,127,0,0,1,65,5};
    assert(!convertVideo(&decoder, mixed, sizeof(mixed), dest));
    assert(decoder.result == VideoMalformed && !decoder.started);
    decoder = (DecoderState){0};
    assert(!convertVideo(&decoder, idr + 11, 6, dest));
    assert(decoder.result == VideoNeedsIDR);
    assert(!convertVideo(&decoder, idr, 6, dest));
    assert(!convertVideo(&decoder, idr + 6, 5, dest));
    assert(convertVideo(&decoder, idr + 11, 6, dest) == 18);
    unsigned char header[12];
    mediaHeader(header, 18, 15, VideoData);
    assert(read32(header) == 18 && read32(header + 4) == 15 && read32(header + 8) == 0x20001);
}

static void static_screen(void) {
    VideoClock clock = {0};
    unsigned char header[12];
    mediaHeader(header, 0, 0, VideoHeartbeat);
    const unsigned char expected[] = {0,0,0,0, 0,0,0,0, 0,2,0,2};
    assert(!memcmp(header, expected, sizeof(expected)));

    // Reproduce the 4s gaps in the H6 log, then hold one picture for 3 minutes.
    const double gaps[] = {4.0, 4.0, 4.0, 4.0, 4.0, 180.0};
    double now = 132.25;
    for (unsigned i = 0; i < sizeof(gaps) / sizeof(*gaps); i++) {
        double picture = now;
        videoPacketWritten(&clock, picture, VideoData);
        assert(!clock.idleReported);
        unsigned beats = 0, notices = 0;
        while (now < picture + gaps[i]) {
            now += 0.25;
            assert(!needsHeartbeat(&clock, now, 0, 0));
            assert(!needsHeartbeat(&clock, now, 1, 1));
            if (needsHeartbeat(&clock, now, 1, 0)) {
                videoPacketWritten(&clock, now, read32(header + 8));
                beats++;
            }
            notices += noteVideoIdle(&clock, now);
            assert(!needsVideoResync(&clock, now, 0, 0));
            assert(clock.lastPicture == picture);
            assert(notices == (now - picture >= 4.0));
        }
        assert(beats == (unsigned)gaps[i]);
    }
    clock = (VideoClock){0};
    assert(!noteVideoIdle(&clock, now - 4));
    videoPacketWritten(&clock, now, VideoHeartbeat);
    assert(!clock.lastPicture && noteVideoIdle(&clock, now));
    clock.waitingSince = now;
    assert(!needsVideoResync(&clock, now + 1.99, 0, 0));
    assert(needsVideoResync(&clock, now + 2, 0, 0));
    assert(!needsVideoResync(&clock, now + 3, 0, 1));
    assert(!needsVideoResync(&clock, now + 60, 1, 0));
}

static void recorded_frames(const char *path) {
    FILE *file = fopen(path, "rb");
    assert(file);
    unsigned char header[12];
    static unsigned char packet[MaxVideo];
    DecoderState decoder = {0};
    unsigned count = 0;
    while (fread(header, 1, sizeof(header), file) == sizeof(header)) {
        unsigned n = read32(header);
        assert(read32(header + 8) == VideoData && n <= MaxVideo);
        assert(fread(packet, 1, n, file) == n);
        assert(convertVideo(&decoder, packet, n, dest) > 0);
        count++;
    }
    assert(feof(file) && count);
    fclose(file);
    printf("H.264 replay: %u frames\n", count);
}

static void audio(void) {
    static unsigned char msg[16 + 96000 * 4 / 5 + 4] = {2};
    unsigned char out[MaxPCMBytes + 1];
    out[MaxPCMBytes] = 17;
    unsigned rates[] = {8000, 16000, 22050, 44100, 48000, 96000};
    for (unsigned i = 0; i < sizeof(rates) / sizeof(*rates); i++) {
        unsigned rate = rates[i];
        write32(msg + 4, rate);
        for (unsigned ch = 1; ch <= 2; ch++) {
            msg[1] = ch;
            PCMState pcm = {0};
            unsigned len = 16 + (rate / 5) * ch * 2;
            assert(convertAudio(&pcm, msg, len, out) == MaxPCMBytes);
            assert(out[MaxPCMBytes] == 17);
            assert(!convertAudio(&pcm, msg, len + ch * 2, out));
            assert(!convertAudio(&pcm, msg, len - 1, out));
        }
    }
    unsigned values[3] = {0};
    CommandFrame format = parse(MusicInit, musicFormat, sizeof(musicFormat));
    assert(parseFields(&format, values) == 7 && values[0] == 48000 && values[1] == 2 && values[2] == 16);
    static AudioMixer mixer;
    write32(msg + 4, AudioRate);
    msg[1] = 1;
    msg[17] = 100;
    msg[19] = 156;
    assert(mixPCM(&mixer, msg, 16 + ChunkFrames * 2, 100, out));
    msg[15] = 1;
    assert(mixPCM(&mixer, msg, 16 + ChunkFrames * 2, 100, out));
    assert(!takePCM(&mixer, 3939, out));
    assert(takePCM(&mixer, 3940, out) && sample16(out) == 32767 && sample16(out + 2) == 32767);
    assert(sample16(out + 4) == -32768 && !takePCM(&mixer, 4900, out));
    assert(mixer.underruns == 1);
}

static void audio_jitter(void) {
    static AudioMixer mixer;
    unsigned char msg[16 + ChunkFrames * 2] = {2,1}, scratch[MaxPCMBytes];
    write32(msg + 4, AudioRate);
    for (unsigned i = 16; i < sizeof(msg); i += 2) { msg[i] = 0xe8; msg[i + 1] = 3; }
    const unsigned jitter[] = {0,720,240,1200,0,480};
    unsigned input = 0, output = 0, mixedPrompt = 0;
    FrameTime first = 4800, firstOutput = 0;
    for (FrameTime now = 0; now < first + 205 * ChunkFrames; now += 48) {
        while (input < 200 && now >= first + input * ChunkFrames + jitter[input % 6]) {
            assert(mixPCM(&mixer, msg, sizeof(msg), now, scratch));
            if (input == 80) {
                msg[15] = 1;
                assert(mixPCM(&mixer, msg, sizeof(msg), now, scratch));
                msg[15] = 0;
            }
            input++;
        }
        while (takePCM(&mixer, now, scratch)) {
            if (!firstOutput) firstOutput = now;
            for (unsigned i = 0; i < AudioChunk; i += 2) {
                int sample = sample16(scratch + i);
                assert(sample == 1000 || sample == 2000);
                if (sample == 2000) mixedPrompt++;
            }
            output++;
        }
        assert(mixer.end - mixer.head <= MixFrames);
        if (output < 200) assert(!mixer.underruns);
    }
    assert(input == 200 && output == 200 && mixedPrompt == ChunkFrames * 2);
    assert(firstOutput == first + 4 * ChunkFrames && !mixer.rebases);
    assert(mixer.underruns == 1);
    // Resume after a true gap with the same stream, without inserting silence.
    FrameTime resume = first + 300 * ChunkFrames;
    assert(mixPCM(&mixer, msg, sizeof(msg), resume, scratch));
    assert(!takePCM(&mixer, resume + 4 * ChunkFrames - 1, scratch));
    assert(takePCM(&mixer, resume + 4 * ChunkFrames, scratch) && sample16(scratch) == 1000);
    assert(mixPCM(&mixer, msg, sizeof(msg), resume + 5 * ChunkFrames, scratch));
    assert(takePCM(&mixer, resume + 20 * ChunkFrames, scratch));
    assert(mixer.rebases == 1);
    puts("PASS: 200 jittered PCM packets, 80 ms prebuffer, continuous samples, overlapping prompt, underrun resume and stalled clock");
}

static void head_unit_info(void) {
    // Public schema with sensitive fields and an unknown future field interleaved.
    const unsigned char input[] = {10,5,'L','i','n','u','x', 34,2,'H','6', 114,3,'H','U','1',
        130,1,6,'S','E','C','R','E','T', 154,1,3,'1','2','3', 168,1,33,
        178,1,5,'T','O','K','E','N', 250,1,2,1,2};
    H6HeadUnit result;
    memset(&result,0x55,sizeof(result));
    assert(h6ParseHeadUnit(input,sizeof(input),&result));
    assert(!strcmp(result.value[1],"Linux") && !strcmp(result.value[4],"H6"));
    assert(!strcmp(result.value[14],"HU1") && !strcmp(result.value[19],"123"));
    assert(!strcmp(result.value[21],"33") && !result.value[16][0] && !result.value[22][0]);
    assert(!(result.present & ((1U<<16)|(1U<<22)|(1U<<23)|(1U<<24))));
    H6HeadUnit before=result;
    const unsigned char bad[][12]={{10,7,'L'},{0},{10,255,255,255,255,255,255,255,255,255,2},{11}};
    unsigned sizes[]={3,1,12,1};
    for(unsigned i=0;i<4;i++) { assert(!h6ParseHeadUnit(bad[i],sizes[i],&result)); assert(!memcmp(&before,&result,sizeof(result))); }
    assert(!h6ParseHeadUnit(input,4097,&result));
    unsigned char longInfo[303]={10,172,2}; memset(longInfo+3,'x',300);
    assert(h6ParseHeadUnit(longInfo,sizeof(longInfo),&result));
    assert(strlen(result.value[1])==256);
    CommandFrame frame={0};
    unsigned char packet[311]={1,47,7,8,0,1,128,3}; memcpy(packet+8,longInfo,303);
    for(unsigned split=0;split<=sizeof(packet);split++) {
        frame=(CommandFrame){0};
        for(unsigned i=0;i<split;i++) assert(appendCommandByte(&frame,packet[i])==(i==sizeof(packet)-1));
        for(unsigned i=split;i<sizeof(packet);i++) assert(appendCommandByte(&frame,packet[i])==(i==sizeof(packet)-1));
        assert(frame.kind==HeadUnitInfo && h6ParseHeadUnit(frame.payload,frame.length,&result));
    }
    unsigned char controlChars[]={10,4,'a',0,10,127};
    assert(h6ParseHeadUnit(controlChars,sizeof(controlChars),&result) && !strcmp(result.value[1],"a   "));
    // Deterministic malformed-input smoke test with guard bytes around the destination.
    struct { unsigned long long a; H6HeadUnit value; unsigned long long b; } guarded={.a=123,.b=456};
    unsigned seed=7; unsigned char noise[512];
    for(unsigned n=0;n<10000;n++) {
        for(unsigned i=0;i<sizeof(noise);i++) { seed=1664525*seed+1013904223; noise[i]=seed>>24; }
        h6ParseHeadUnit(noise,n%sizeof(noise),&guarded.value);
        assert(guarded.a==123 && guarded.b==456);
    }
    puts("PASS: vehicle public fields, version/SDK, sensitive-field exclusion, malformed and long protobuf, TCP splits, 10000 bounded fuzz cases");
}
static void audio_buffer_options(void) {
    unsigned ms[]={60,80,120,160};
    static AudioMixer mixer;
    unsigned char msg[16+ChunkFrames*2]={2,1}, scratch[MaxPCMBytes];
    write32(msg+4,AudioRate);
    for(unsigned i=0;i<4;i++) {
        memset(&mixer,0,sizeof(mixer)); mixer.prebufferFrames=ms[i]*(AudioRate/1000);
        assert(mixPCM(&mixer,msg,sizeof(msg),100,scratch));
        FrameTime first=100+mixer.prebufferFrames;
        assert(!takePCM(&mixer,first-1,scratch));
        assert(takePCM(&mixer,first,scratch));
        assert(!takePCM(&mixer,first+ChunkFrames,scratch) && mixer.underruns==1);
        assert(mixPCM(&mixer,msg,sizeof(msg),first+5*ChunkFrames,scratch));
        FrameTime resumed=first+5*ChunkFrames+mixer.prebufferFrames;
        assert(!takePCM(&mixer,resumed-1,scratch)); assert(takePCM(&mixer,resumed,scratch));
    }
    puts("PASS: 60/80/120/160 ms audio prebuffer deadlines and underrun resume");
}
static void media_keys(void) {
    // Replay real CarLife key messages through the incremental frame parser.
    unsigned char packet[] = {0,2,7,8,0,6,0x80,8,8,0x10};
    for (unsigned key = 0; key < 256; key++) {
        unsigned expected = key == 0x10 ? 1 : key == 0x0f ? 2 : 0;
        assert(h6MediaKeyReport(key) == expected);
    }
    assert(!h6MediaKeyReport(0xffffffff));
    for (unsigned key = 0x0f; key <= 0x10; key++) {
        packet[9] = key;
        for (unsigned split = 0; split <= sizeof(packet); split++) {
            CommandFrame frame = {0}; ControlEvent event;
            for (unsigned i = 0; i < split; i++)
                assert(appendCommandByte(&frame, packet[i]) == (i == sizeof(packet)-1));
            for (unsigned i = split; i < sizeof(packet); i++)
                assert(appendCommandByte(&frame, packet[i]) == (i == sizeof(packet)-1));
            assert(frame.kind == HardKey && parseControl(&frame, &event, (ControlEvent){0}));
            assert(h6MediaKeyReport(event.action) == (key == 0x10 ? 1 : 2));
        }
    }
    // Decode the short HID items: report length must be 8 bits, with the two
    // track usages occupying the low bits and six constant padding bits.
    const unsigned char *descriptor = h6MediaKeyDescriptor();
    unsigned size=0, count=0, bits=0, page=0, usages[3]={0}, n=0, inputs=0;
    for (unsigned i=0; i<H6MediaDescriptorLength;) {
        unsigned tag=descriptor[i++], length=tag&3, value=0;
        assert(length != 3 && i+length <= H6MediaDescriptorLength);
        for (unsigned j=0; j<length; j++) value |= descriptor[i++] << (8*j);
        if (tag==0x05) page=value;
        if (tag==0x09) { assert(n<3); usages[n++]=value; }
        if (tag==0x75) size=value;
        if (tag==0x95) count=value;
        if (tag==0x81) {
            if (!inputs++) assert(bits==0 && size==1 && count==2 && value==2);
            else assert(bits==2 && size==6 && count==1 && value==3);
            bits += size*count;
        }
    }
    assert(page==0x0c && bits==8 && inputs==2 && n==3);
    assert(usages[0]==1 && usages[1]==0xb5 && usages[2]==0xb6);
    puts("PASS: CarLife next/previous keys at every TCP split, unknown-key rejection, HID usages and report layout");
}
int main(int argc, char **argv) {
    media_keys();
    head_unit_info(); audio_buffer_options();
    video_recovery();
    input_stream();
    command_metadata_handshake();
    h6_device_header();
    handshake();
    video();
    static_screen();
    audio();
    audio_jitter();
    if (argc == 2) recorded_frames(argv[1]);
    puts("PASS: CarLife negotiation, short writes, touch, H.264 resync, idle heartbeat, PCM resampling and mixing");
    return 0;
}
