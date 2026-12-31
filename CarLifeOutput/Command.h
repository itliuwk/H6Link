#pragma once

enum {
    VersionRequest = 0x00018001, VersionMatch = 0x00010002,
    HeadUnitInfo = 0x00018003, MobileInfo = 0x00010004, Statistics = 0x00018027,
    VideoInit = 0x00018007, VideoReady = 0x00010008, VideoStart = 0x00018009,
    VideoPause = 0x0001800A, VideoReset = 0x0001800B, VideoData = 0x00020001,
    VideoHeartbeat = 0x00020002,
    ChangeRate = 0x0001800C, RateChanged = 0x0001000D, Foreground = 0x0001001B,
    TouchAction = 0x00068001, TouchDown = 0x00068002, TouchUp = 0x00068003,
    TouchMove = 0x00068004, TouchClick = 0x00068005, TouchDouble = 0x00068006,
    TouchLong = 0x00068007, HardKey = 0x00068008, TouchBegin = 0x0006800A,
    ModuleStatus = 0x00018028, ReadSize = 4096
};

typedef struct {
    unsigned char header[8], payload[4096];
    unsigned used, length, kind;
} CommandFrame;

static void write32(unsigned char *out, unsigned value) {
    out[0] = value >> 24;
    out[1] = value >> 16;
    out[2] = value >> 8;
    out[3] = value;
}

static int appendCommandByte(CommandFrame *frame, unsigned char byte) {
    if (frame->used < sizeof(frame->header)) {
        frame->header[frame->used++] = byte;
        if (frame->used < sizeof(frame->header)) return 0;
        const unsigned char *h = frame->header;
        frame->length = ((unsigned)h[0] << 8) | h[1];
        frame->kind = ((unsigned)h[4] << 24) | ((unsigned)h[5] << 16) |
                      ((unsigned)h[6] << 8) | h[7];
    } else {
        if (frame->length <= sizeof(frame->payload)) {
            frame->payload[frame->used - sizeof(frame->header)] = byte;
        }
        frame->used++;
    }
    return frame->used == sizeof(frame->header) + frame->length;
}

typedef struct { unsigned width, height, fps; } VideoRequest;

static int readVarint(const CommandFrame *frame, unsigned *index, unsigned *value) {
    *value = 0;
    for (unsigned shift = 0; shift <= 28 && *index < frame->length; shift += 7) {
        unsigned byte = frame->payload[(*index)++];
        if (shift == 28 && byte > 15) return 0;
        *value |= (byte & 127U) << shift;
        if (!(byte & 128)) return 1;
    }
    return 0;
}

// Fields this protocol does not use are skipped by wire type instead of rejected, so a
// firmware that appends optional fields (a length-delimited string, a 64-bit counter,
// a pressure value) still reaches the handler.
static int skipWire(const CommandFrame *frame, unsigned *index, unsigned wire) {
    unsigned value, length, bytes;
    switch (wire) {
        case 0: return readVarint(frame, index, &value);
        case 1: bytes = 8; break;
        case 2:
            if (!readVarint(frame, index, &length) || length > frame->length - *index) return 0;
            *index += length;
            return 1;
        case 5: bytes = 4; break;
        default: return 0;
    }
    if (bytes > frame->length - *index) return 0;
    *index += bytes;
    return 1;
}

// The video parameters and the single-point control messages use up to three varints.
static unsigned parseFields(const CommandFrame *frame, unsigned values[3]) {
    if (frame->length > sizeof(frame->payload)) return 0;
    unsigned index = 0, fields = 0;
    while (index < frame->length) {
        unsigned tag, value = 0, field, wire;
        if (!readVarint(frame, &index, &tag) || !tag) return 0;
        field = tag >> 3;
        wire = tag & 7;
        if (!field) return 0;
        if (wire == 0) {
            if (!readVarint(frame, &index, &value)) return 0;
            if (field <= 3) {
                values[field - 1] = value;
                fields |= 1U << (field - 1);
            }
        } else if (!skipWire(frame, &index, wire)) {
            return 0;
        }
    }
    return fields;
}

static int isVersion10(const CommandFrame *frame) {
    // Header bytes 2 and 3 are opaque transport metadata, including 07 08 on H6.
    // Field 1 carries the CarLife version; length and trailing fields are not part of it.
    unsigned values[3] = {0};
    if (frame->kind != VersionRequest) return 0;
    return (parseFields(frame, values) & 1) && values[0] == 1;
}

static int parseVideoRequest(const CommandFrame *frame, VideoRequest *request) {
    unsigned values[3] = {0};
    if (parseFields(frame, values) != 7) return 0;
    *request = (VideoRequest){values[0], values[1], values[2]};
    return request->width && request->height &&
           request->width <= 16384 && request->height <= 16384 && request->fps <= 0x7fffffff;
}

typedef struct { unsigned action, x, y; } ControlEvent;

static int parseControl(const CommandFrame *frame, ControlEvent *event, ControlEvent previous) {
    unsigned values[3] = {0};
    unsigned fields = parseFields(frame, values);
    if (frame->kind == TouchAction && fields == 1 && (values[0] == 1 || values[0] == 3)) {
        *event = (ControlEvent){values[0], previous.x, previous.y};
        return 1;
    }
    if (frame->kind == TouchAction && fields == 7) {
        *event = (ControlEvent){values[0], values[1], values[2]};
        return 1;
    }
    if (frame->kind == HardKey && fields == 1) {
        *event = (ControlEvent){.action = values[0]};
        return 1;
    }
    if (((frame->kind >= TouchDown && frame->kind <= TouchLong) || frame->kind == TouchBegin) && fields == 3) {
        *event = (ControlEvent){frame->kind, values[0], values[1]};
        return 1;
    }
    return 0;
}

typedef struct {
    unsigned char bytes[48];
    unsigned size, kind;
} Reply;

typedef struct {
    CommandFrame frame;
    // One read yields at most one reply per eight bytes, including a partial prior frame.
    Reply replies[ReadSize / 8];
    unsigned next, queued, sentBytes;
    int versionAccepted;
    VideoRequest format;
    unsigned fps;
    int initialized, playing;
} CommandSession;

static void queueReply(CommandSession *session, unsigned kind, const unsigned char *data, unsigned length) {
    Reply *reply = &session->replies[session->queued++];
    reply->size = 8 + length;
    reply->kind = kind;
    write32(reply->bytes, length << 16);
    write32(reply->bytes + 4, kind);
    if (length) memcpy(reply->bytes + 8, data, length);
}

// H6 uses a 720p landscape viewport. This build only negotiates the tested resolution.
static unsigned videoRate(unsigned requested) {
    return requested && requested < 30 ? requested : 30;
}

static int handleCommand(CommandSession *session, VideoRequest *requested) {
    const CommandFrame *frame = &session->frame;
    if (frame->kind == VersionRequest) {
        session->versionAccepted = isVersion10(frame);
        session->initialized = session->playing = 0;
        session->format = (VideoRequest){0};
        if (!session->versionAccepted) return 0;
        const unsigned char match[] = {8, 1};
        queueReply(session, VersionMatch, match, sizeof(match));
        return 1;
    }
    if (!session->versionAccepted) return 0;
    switch (frame->kind) {
        case HeadUnitInfo: {
            // CarlifeDeviceInfo: OS, brand, manufacturer and model only.
            static const unsigned char info[] = "\x0A\x03" "iOS" "\x22\x05" "Apple"
                                                "\x6A\x05" "Apple" "\x72\x06" "iPhone";
            _Static_assert(sizeof(info) - 1 <= sizeof(((Reply *)0)->bytes) - 8, "device info too long");
            queueReply(session, MobileInfo, info, sizeof(info) - 1);
            return 1;
        }
        case VideoInit: {
            session->playing = session->initialized = 0;
            session->format = (VideoRequest){0};
            if (!parseVideoRequest(frame, requested)) return 0;
            if (requested->width != 1280 || requested->height != 720) return 0;
            session->format = *requested;
            session->fps = videoRate(requested->fps);
            unsigned w = requested->width, h = requested->height;
            unsigned char config[] = {8, (w & 127) | 128, w >> 7,
                                      16, (h & 127) | 128, h >> 7, 24, session->fps};
            queueReply(session, VideoReady, config, sizeof(config));
            return 1;
        }
        case VideoStart:
            session->playing = session->format.width != 0;
            return session->playing;
        case VideoPause:
            session->playing = 0;
            return 1;
        case VideoReset:
            return session->format.width != 0;
        case ChangeRate: {
            unsigned values[3] = {0};
            if (!session->format.width || parseFields(frame, values) != 1 || values[0] > 0x7fffffff) return 0;
            session->fps = videoRate(values[0]);
            const unsigned char rate[] = {8, session->fps};
            queueReply(session, RateChanged, rate, sizeof(rate));
            return 1;
        }
        default: return 0;
    }
}

// A short write resumes at the saved offset. The caller checks for completion.
static int sendPart(int fd, const unsigned char *data, unsigned size, unsigned *offset) {
    long written = send(fd, data + *offset, size - *offset, MSG_DONTWAIT);
    if (written < 0) {
        int failure = errno;
        if (failure == EAGAIN || failure == EINTR) return 0;
        return failure;
    }
    if (written == 0) return EPIPE;
    *offset += (unsigned)written;
    return 0;
}

