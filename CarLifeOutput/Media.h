#pragma once
// SPDX-License-Identifier: GPL-3.0-or-later
// CarMode 6.5 browser media -> H6 CarLife TCP. The caller owns all storage.
enum {
    MusicInit = 0x30001, MusicStop = 0x30002, MusicData = 0x30006,
    MaxVideo = 2 * 1024 * 1024, ParameterLimit = 4096,
    AudioRate = 48000, ChunkFrames = AudioRate / 50, AudioChunk = ChunkFrames * 4,
    MaxPCMBytes = 4 * AudioRate / 5, MixFrames = 2 * AudioRate, TrackCount = 4
};
static const unsigned char musicFormat[] = {8, 0x80, 0xf7, 2, 16, 2, 24, 16};

static unsigned read32(const unsigned char *p) {
    return ((unsigned)p[0] << 24) | ((unsigned)p[1] << 16) | ((unsigned)p[2] << 8) | p[3];
}

static void mediaHeader(unsigned char *packet, unsigned length, unsigned timeMS, unsigned kind) {
    write32(packet, length);
    write32(packet + 4, timeMS);
    write32(packet + 8, kind);
}

// CarPlay can stop producing frames on a static screen. Only a completed
// picture ends an idle period. A heartbeat advances the TCP clock alone.
typedef struct {
    double lastPacket, lastPicture, lastInput, readySince;
    double waitingSince;
    int idleReported;
} VideoClock;

static int needsHeartbeat(const VideoClock *clock, double now, int playing, int pending) {
    return playing && !pending && now - clock->lastPacket >= 1.0;
}

static int noteVideoIdle(VideoClock *clock, double now) {
    if (!clock->readySince) clock->readySince = now;
    double reference = clock->lastPicture ? clock->lastPicture : clock->readySince;
    if (clock->idleReported || now - reference < 4.0) return 0;
    clock->idleReported = 1;
    return 1;
}

static void videoPacketWritten(VideoClock *clock, double now, unsigned kind) {
    clock->lastPacket = now;
    if (kind == VideoData) {
        clock->lastPicture = now;
        clock->idleReported = 0;
    }
}

// A static screen needs only heartbeats. Recover once if the receiver lost
// its reference picture and the source still hasn't supplied a usable IDR.
static int needsVideoResync(const VideoClock *clock, double now, int retried, int pending) {
    return !retried && !pending && clock->waitingSince && now - clock->waitingSince >= 2.0;
}

typedef struct {
    unsigned char data[ParameterLimit];
    unsigned length;
} ParameterSet;

typedef struct {
    ParameterSet sps, pps;
    int started;
    enum { VideoMalformed, VideoMetadata, VideoNeedsIDR, VideoKeyframe, VideoDelta } result;
} DecoderState;

static unsigned startCode(const unsigned char *data, unsigned size, unsigned at) {
    while (at + 2 < size) {
        if (!data[at] && !data[at+1] && data[at+2] == 1) return at;
        at++;
    }
    return size;
}

static unsigned putUnit(unsigned char *dst, const unsigned char *src, unsigned length) {
    write32(dst, 1);
    memcpy(dst + 4, src, length);
    return 4 + length;
}

static int updateParameter(ParameterSet *set, const unsigned char *data, unsigned length) {
    if (!length || (set->length == length && !memcmp(set->data, data, length))) return 0;
    memcpy(set->data, data, length);
    set->length = length;
    return 1;
}

// The browser sends one complete Annex B access unit per message. Normalize
// three/four byte prefixes, cache separate parameter sets and wait for an IDR.
// Destination capacity is 2*size + 2*(ParameterLimit + 4).
static unsigned convertVideo(DecoderState *state, const unsigned char *data, unsigned size,
                             unsigned char *dest) {
    // Commit parameters only after validating the whole message. An invalid
    // picture breaks the prediction chain until the next live keyframe.
    int synced = state->started;
    state->started = 0;
    state->result = VideoMalformed;
    if (size < 4 || size > MaxVideo) return 0;
    unsigned code = startCode(data, size, 0);
    if (code == size) return 0;
    for (unsigned i = 0; i < code; i++) if (data[i]) return 0;
    const unsigned char *sps = 0, *pps = 0;
    unsigned spsLength = 0, ppsLength = 0;
    unsigned written = 0, picture = 0;
    while (code < size) {
        unsigned begin = code + 3;
        code = startCode(data, size, begin);
        unsigned end = code;
        while (end > begin && !data[end - 1]) end--;
        if (begin == end || (data[begin] & 128)) return 0;
        unsigned type = data[begin] & 31, length = end - begin;
        if (type == 7 || type == 8) {
            if (picture || length < 2 || length > ParameterLimit) return 0;
            if (type == 7) {
                sps = data + begin;
                spsLength = length;
            } else {
                pps = data + begin;
                ppsLength = length;
            }
        } else if (type == 5 || type == 1) {
            if (length < 2 || (picture && picture != type)) return 0;
            if (!picture && type == 5) {
                written += putUnit(dest, sps ? sps : state->sps.data, sps ? spsLength : state->sps.length);
                written += putUnit(dest + written, pps ? pps : state->pps.data, pps ? ppsLength : state->pps.length);
            }
            picture = type;
            written += putUnit(dest + written, data + begin, length);
        } else if (type == 9 && picture) return 0;
    }
    if (updateParameter(&state->sps, sps, spsLength)) synced = 0;
    if (updateParameter(&state->pps, pps, ppsLength)) synced = 0;
    if (!picture) {
        state->started = synced;
        state->result = VideoMetadata;
        return 0;
    }
    if (!state->sps.length || !state->pps.length || (picture == 1 && !synced)) {
        state->result = VideoNeedsIDR;
        return 0;
    }
    state->started = 1;
    state->result = picture == 5 ? VideoKeyframe : VideoDelta;
    return written;
}

typedef struct {
    unsigned rate, channels, streamHi, streamLo;
    int previous[2];
    unsigned phase;
} PCMState;

static int sample16(const unsigned char *src) {
    return (short)(src[0] | (src[1] << 8));
}

// Resample across packet boundaries on an integer time base. Input is the
// complete type-2 browser packet. Limit an individual packet to 200 ms.
static unsigned convertAudio(PCMState *state, const unsigned char *msg, unsigned size,
                             unsigned char out[MaxPCMBytes]) {
    if (size <= 16 || msg[0] != 2) return 0;
    unsigned channels = msg[1], rate = read32(msg + 4);
    if ((channels != 1 && channels != 2) || rate < 8000 || rate > 96000 ||
        (size - 16) % (channels * 2) || (size - 16) / (channels * 2) > rate / 5) return 0;
    unsigned hi = read32(msg + 8), lo = read32(msg + 12);
    const unsigned char *src = msg + 16;
    if (state->rate != rate || state->channels != channels || state->streamHi != hi || state->streamLo != lo) {
        *state = (PCMState){rate, channels, hi, lo, {sample16(src), sample16(src + (channels - 1) * 2)}, rate};
    }
    unsigned used = 0;
    for (; src < msg + size; src += channels * 2) {
        int current[2] = {sample16(src), sample16(src + (channels - 1) * 2)};
        while (state->phase <= AudioRate) {
            if (used > MaxPCMBytes - 4) return 0;
            for (unsigned ch = 0; ch < 2; ch++) {
                int delta = current[ch] - state->previous[ch];
                int sample = state->previous[ch] + (int)((long long)delta * state->phase / AudioRate);
                out[used++] = (unsigned char)sample;
                out[used++] = (unsigned char)((unsigned)sample >> 8);
            }
            state->phase += rate;
        }
        state->phase -= AudioRate;
        memcpy(state->previous, current, sizeof(current));
    }
    return used;
}

// CarMode can overlap navigation prompts and music. Align each stream on
// a shared 48 kHz clock before sending one stereo mix to the H6 music port.
typedef unsigned long long FrameTime;
typedef struct {
    PCMState pcm;
    FrameTime next;
} AudioTrack;
typedef struct {
    AudioTrack tracks[TrackCount];
    FrameTime head, end, deadline, lastOutput, waitingSince;
    unsigned initialized, underruns, rebases, prebufferFrames;
    // Opt-in USB playout policy. Zero preserves the legacy browser/test path.
    unsigned steady, starving, silentFrames, concealedFrames, trimmedFrames;
    unsigned fadeFrames;
    // Native receivers may deliver a group of AAC packets at once. Learn the
    // delivery gap without moving the media cursor or discarding that group.
    unsigned adaptive, adaptiveFrames, maxArrivalGap, lastArrivalGap;
    FrameTime lastArrival, inputFrames;
    int lastSample[2];
    int mix[MixFrames][2];
} AudioMixer;

static unsigned audioTarget(const AudioMixer *mixer) {
    unsigned base = mixer->prebufferFrames ? mixer->prebufferFrames : 4 * ChunkFrames;
    return mixer->adaptive && mixer->adaptiveFrames > base ? mixer->adaptiveFrames : base;
}

static void trimPCM(AudioMixer *mixer, FrameTime keep) {
    if (mixer->end <= mixer->head + keep) return;
    FrameTime until = mixer->end - keep;
    while (mixer->head < until) {
        int *pair = mixer->mix[mixer->head++ % MixFrames];
        pair[0] = pair[1] = 0;
        mixer->trimmedFrames++;
    }
    mixer->fadeFrames = AudioRate / 200;
}

static int mixPCM(AudioMixer *mixer, const unsigned char *message, unsigned size,
                  FrameTime now, unsigned char scratch[MaxPCMBytes]) {
    if (size <= 16) return 0;
    unsigned hi = read32(message + 8), lo = read32(message + 12);
    AudioTrack *track = 0;
    for (unsigned i = 0; i < TrackCount; i++) {
        AudioTrack *candidate = &mixer->tracks[i];
        if (candidate->pcm.rate && candidate->pcm.streamHi == hi && candidate->pcm.streamLo == lo) {
            track = candidate;
            break;
        }
        if (candidate->next <= mixer->head) track = candidate;
    }
    if (!track) return 0;
    PCMState pcm = track->pcm;
    unsigned count = convertAudio(&pcm, message, size, scratch) / 4;
    if (!count) return 0;
    if (mixer->adaptive) {
        if (mixer->lastArrival && now > mixer->lastArrival) {
            FrameTime gap = now - mixer->lastArrival;
            mixer->lastArrivalGap = gap > AudioRate * 10 ? AudioRate * 10 : (unsigned)gap;
            if (mixer->lastArrivalGap > mixer->maxArrivalGap) mixer->maxArrivalGap = mixer->lastArrivalGap;
            // Pauses longer than one second are not packet jitter. The delivery
            // target grows during a session and resets on an explicit restart.
            if (gap < AudioRate && gap > 2 * ChunkFrames) {
                unsigned target = (unsigned)gap + 3 * ChunkFrames;
                if (target > 3 * AudioRate / 4) target = 3 * AudioRate / 4;
                if (target > mixer->adaptiveFrames) mixer->adaptiveFrames = target;
            }
        }
        mixer->lastArrival = now;
    }
    if (!mixer->initialized) {
        mixer->initialized = 1;
        mixer->head = mixer->end = now;
    }
    // Leave room for the entire incoming packet before converting it into the ring.
    // A delayed reader keeps recent audio instead of rejecting a whole batch.
    if (mixer->steady && mixer->end + count > mixer->head + MixFrames)
        trimPCM(mixer, MixFrames - count);
    FrameTime start = track->next;
    // Media positions remain contiguous despite packet arrival jitter.
    // A new overlapping stream starts at the current playback position.
    if (start < mixer->head) start = mixer->head;
    if (start + count > mixer->head + MixFrames) return 0;
    for (unsigned i = 0; i < count; i++) {
        int *pair = mixer->mix[(start + i) % MixFrames];
        pair[0] += sample16(scratch + 4 * i);
        pair[1] += sample16(scratch + 4 * i + 2);
    }
    track->pcm = pcm;
    track->next = start + count;
    mixer->inputFrames += count;
    if (track->next > mixer->end) mixer->end = track->next;
    if (mixer->steady) {
        // Startup/restart waits for real buffered samples, not just elapsed time.
        unsigned target = audioTarget(mixer);
        unsigned margin = mixer->adaptive ? AudioRate / 2 : 5 * ChunkFrames;
        if (mixer->end > mixer->head + target + margin)
            trimPCM(mixer, target + (mixer->adaptive ? AudioRate / 4 : 2 * ChunkFrames));
        if (!mixer->deadline) {
            if (!mixer->waitingSince) mixer->waitingSince = now;
            if (mixer->end - mixer->head >= target) {
                // A whole group arriving at once is not elapsed prebuffer time.
                // Keep a delivery cushion before starting the hardware clock.
                FrameTime ready = mixer->waitingSince + target;
                mixer->deadline = mixer->adaptive && ready > now ? ready : now;
                mixer->waitingSince = 0;
            }
        }
    } else if (!mixer->deadline) mixer->deadline = now + audioTarget(mixer);
    return 1;
}

// A nonblocking write can finish long after a chunk was taken. Pace the next
// chunk from that completion too, so an unblocked socket cannot send a burst.
static inline void pcmWritten(AudioMixer *mixer, FrameTime now) {
    if (!mixer->steady || !mixer->deadline) return;
    mixer->lastOutput = now;
    if (mixer->deadline <= now) {
        mixer->deadline = now + ChunkFrames;
        mixer->rebases++;
    }
}

static int takePCM(AudioMixer *mixer, FrameTime now, unsigned char out[AudioChunk]) {
    // A short navigation cue may end before filling the target. Bound its initial
    // wait so a sub-prebuffer prompt is still heard, and never leaks into the next cue.
    if (mixer->steady && !mixer->deadline && mixer->end > mixer->head &&
        mixer->waitingSince && now >= mixer->waitingSince + audioTarget(mixer)) {
        mixer->deadline = now; mixer->waitingSince = 0;
    }
    if (!mixer->deadline || now < mixer->deadline) return 0;
    if (mixer->steady) {
        if (mixer->lastOutput && now < mixer->lastOutput + 3 * ChunkFrames / 4) return 0;
        // At most one chunk per call time, even after the worker was descheduled.
        if (now >= mixer->deadline + ChunkFrames) {
            mixer->deadline = now;
            mixer->rebases++;
        }
        FrameTime available = mixer->end - mixer->head;
        if (available < ChunkFrames) {
            if (!mixer->starving) { mixer->underruns++; mixer->starving = 1; }
            // Bridge short gaps with silence on the existing clock. A genuine pause
            // stops after 200 ms and restarts only when the buffer is filled again.
            if (mixer->silentFrames >= AudioRate / 5) {
                mixer->deadline = 0; mixer->waitingSince = 0; return 0;
            }
            mixer->silentFrames += ChunkFrames - (unsigned)available;
            mixer->concealedFrames += ChunkFrames - (unsigned)available;
        } else {
            if (mixer->starving) mixer->fadeFrames = AudioRate / 200;
            mixer->starving = mixer->silentFrames = 0;
        }
        unsigned fade = mixer->fadeFrames;
        for (unsigned i = 0; i < ChunkFrames; i++) {
            int *pair = mixer->mix[mixer->head++ % MixFrames];
            for (unsigned ch = 0; ch < 2; ch++) {
                int value = i < available ? pair[ch] : 0;
                if (value > 32767) value = 32767;
                if (value < -32768) value = -32768;
                if (i < fade) value = mixer->lastSample[ch] +
                    (value - mixer->lastSample[ch]) * (int)(i + 1) / (int)fade;
                // Fade to zero at a partial chunk boundary instead of clicking.
                if (available < ChunkFrames && i < available && available - i <= AudioRate / 200)
                    value = value * (int)(available - i - 1) / (AudioRate / 200);
                *out++ = (unsigned char)value;
                *out++ = (unsigned char)((unsigned)value >> 8);
                if (i == ChunkFrames - 1) mixer->lastSample[ch] = value;
                pair[ch] = 0;
            }
        }
        mixer->fadeFrames = 0;
        mixer->lastOutput = now;
        if (mixer->end < mixer->head) mixer->end = mixer->head;
        mixer->deadline += ChunkFrames;
        return 1;
    }
    if (mixer->head + ChunkFrames > mixer->end) {
        mixer->deadline = 0;
        mixer->underruns++;
        return 0;
    }
    // A delayed caller resumes at the wall clock instead of bursting stale PCM.
    if (now > mixer->deadline + 4 * ChunkFrames) {
        mixer->deadline = now;
        mixer->rebases++;
    }
    for (unsigned i = 0; i < ChunkFrames; i++) {
        int *pair = mixer->mix[mixer->head++ % MixFrames];
        for (unsigned ch = 0; ch < 2; ch++) {
            int value = pair[ch];
            if (value > 32767) value = 32767;
            if (value < -32768) value = -32768;
            *out++ = (unsigned char)value;
            *out++ = (unsigned char)((unsigned)value >> 8);
            pair[ch] = 0;
        }
    }
    mixer->deadline += ChunkFrames;
    return 1;
}
