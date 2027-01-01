// SPDX-License-Identifier: GPL-3.0-or-later
#include "SoftwareVideo.h"
#include "PreviewPixels.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <x264.h>

struct H6SoftwareVideo {
    AVCodecContext *decoder;
    AVFrame *decoded, *latest;
    AVPacket *packet;
    x264_t *encoder;
    x264_picture_t picture;
    int pictureAllocated, fresh, previewReady;
    int fps, crf, mbps;
    int64_t frame;
    uint8_t rangeMap[2][256];
    char inputInfo[256], outputInfo[256], errorInfo[512];
    int colorMatrix, colorPrimaries, colorTransfer;
    const char *stage;
};

static int openDecoder(H6SoftwareVideo *video) {
    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_H264);
    if (!codec) return AVERROR_DECODER_NOT_FOUND;
    video->decoder = avcodec_alloc_context3(codec);
    if (!video->decoder) return AVERROR(ENOMEM);
    video->decoder->thread_count = 2;
    video->decoder->thread_type = FF_THREAD_SLICE;
    video->decoder->max_pixels = 4096 * 4096;
    video->decoder->flags |= AV_CODEC_FLAG_LOW_DELAY;
    return avcodec_open2(video->decoder, codec, NULL);
}
static int frameIsFullRange(const AVFrame *frame) {
    if (frame->color_range == AVCOL_RANGE_MPEG) return 0;
    return frame->color_range == AVCOL_RANGE_JPEG || frame->format == AV_PIX_FMT_YUVJ420P;
}

H6SoftwareVideo *h6SoftVideoCreate(void) {
    H6SoftwareVideo *video = calloc(1, sizeof(*video));
    if (!video) return NULL;
    video->fps = 20; video->crf = 18; video->mbps = 14;
    for (int i = 0; i < 256; i++) {
        video->rangeMap[0][i] = 16 + (i * 219 + 127) / 255;
        video->rangeMap[1][i] = 16 + (i * 224 + 127) / 255;
    }
    video->decoded = av_frame_alloc(); video->latest = av_frame_alloc();
    video->packet = av_packet_alloc();
    if (!video->decoded || !video->latest || !video->packet) {
        h6SoftVideoDestroy(video); return NULL;
    }
    if (openDecoder(video) < 0) { h6SoftVideoDestroy(video); return NULL; }
    return video;
}
int h6SoftVideoConfigure(H6SoftwareVideo *video, int fps, int crf, int mbps) {
    if (!video || video->encoder || fps < 10 || fps > 20 || crf < 18 || crf > 26 || mbps < 6 || mbps > 14) return 0;
    video->fps = fps; video->crf = crf; video->mbps = mbps;
    return 1;
}
void h6SoftVideoDestroy(H6SoftwareVideo *video) {
    if (!video) return;
    avcodec_free_context(&video->decoder);
    av_frame_free(&video->decoded); av_frame_free(&video->latest);
    av_packet_free(&video->packet);
    if (video->encoder) x264_encoder_close(video->encoder);
    if (video->pictureAllocated) x264_picture_clean(&video->picture);
    free(video);
}
void h6SoftVideoReset(H6SoftwareVideo *video) {
    if (!video) return;
    // Changed SPS must not inherit the previous session's pixel format or range.
    // Reopen lazily at the next IDR, which the caller supplies with SPS and PPS.
    avcodec_free_context(&video->decoder);
    av_frame_unref(video->decoded); av_packet_unref(video->packet);
    av_frame_unref(video->latest); video->fresh = 0; video->previewReady = 0;
    video->inputInfo[0] = 0;
}
int h6SoftVideoDecode(H6SoftwareVideo *video, const uint8_t *bytes, size_t count) {
    if (video) video->stage = "input validation";
    if (!video || !bytes || !count || count > 2 * 1024 * 1024) return AVERROR(EINVAL);
    if (!video->decoder) {
        video->stage = "H.264 decoder reopen";
        int opened = openDecoder(video);
        if (opened < 0) { avcodec_free_context(&video->decoder); return opened; }
    }
    av_packet_unref(video->packet);
    video->stage = "packet allocation";
    int result = av_new_packet(video->packet, (int)count);
    if (result < 0) return result;
    memcpy(video->packet->data, bytes, count);
    video->stage = "H.264 packet decode";
    result = avcodec_send_packet(video->decoder, video->packet);
    av_packet_unref(video->packet);
    if (result < 0) return result;
    int decoded = 0;
    video->stage = "H.264 frame receive";
    while ((result = avcodec_receive_frame(video->decoder, video->decoded)) >= 0) {
        AVFrame *frame = video->decoded;
        const char *format = av_get_pix_fmt_name(frame->format);
        int fullRange = frameIsFullRange(frame);
        snprintf(video->inputInfo, sizeof(video->inputInfo), "%dx%d format=%s range=%s profile=%d level=%d matrix=%d primaries=%d transfer=%d",
                 frame->width, frame->height, format ? format : "unknown", fullRange ? "full" : "limited",
                 video->decoder->profile, video->decoder->level, frame->colorspace, frame->color_primaries, frame->color_trc);
        if ((frame->format != AV_PIX_FMT_YUV420P && frame->format != AV_PIX_FMT_YUVJ420P) || frame->width < 2 ||
            frame->height < 2 || frame->width > 4096 || frame->height > 4096) {
            video->stage = "unsupported decoded image";
            av_frame_unref(video->decoded); return AVERROR(ENOSYS);
        }
        av_frame_unref(video->latest);
        av_frame_move_ref(video->latest, video->decoded);
        video->fresh = 1; decoded++;
    }
    return result == AVERROR(EAGAIN) || result == AVERROR_EOF ? decoded : result;
}
static int colorTag(int value, const char *const names[], int count) {
    return value >= 0 && value < count && names[value][0] ? value : 2;
}
static int prepareEncoder(H6SoftwareVideo *video) {
    x264_param_t params;
    if (x264_param_default_preset(&params, "superfast", "zerolatency") < 0) return -1;
    params.i_width = 1280; params.i_height = 720;
    params.i_csp = X264_CSP_I420; params.i_bitdepth = 8;
    params.vui.b_fullrange = 0;
    params.vui.i_sar_width = 1; params.vui.i_sar_height = 1;
    params.vui.i_colmatrix = video->colorMatrix;
    params.vui.i_colorprim = video->colorPrimaries;
    params.vui.i_transfer = video->colorTransfer;
    params.i_fps_num = video->fps; params.i_fps_den = 1;
    params.i_timebase_num = 1; params.i_timebase_den = video->fps;
    params.b_vfr_input = 0; params.i_keyint_max = 1; params.i_keyint_min = 1;
    params.b_repeat_headers = 1; params.b_annexb = 1;
    params.i_threads = 2; params.b_sliced_threads = 1; params.i_sync_lookahead = 0;
    params.rc.i_rc_method = X264_RC_CRF; params.rc.f_rf_constant = video->crf;
    // Level 3.1 Baseline permits a 14 Mbit/s VBV. Keep every picture independent.
    params.rc.i_vbv_max_bitrate = video->mbps * 1000; params.rc.i_vbv_buffer_size = video->mbps * 1000;
    params.i_level_idc = 31; params.i_log_level = X264_LOG_NONE;
    if (x264_param_apply_profile(&params, "baseline") < 0) return -1;
    video->encoder = x264_encoder_open(&params);
    if (!video->encoder) return -1;
    if (!video->pictureAllocated && x264_picture_alloc(&video->picture, X264_CSP_I420, 1280, 720) < 0) {
        x264_encoder_close(video->encoder); video->encoder = NULL; return -1;
    }
    video->pictureAllocated = 1;
    snprintf(video->outputInfo, sizeof(video->outputInfo),
             "1280x720 Baseline 3.1 all-IDR %dfps superfast CRF%d VBV%dMbps limited matrix=%d primaries=%d transfer=%d",
             video->fps, video->crf, video->mbps, video->colorMatrix, video->colorPrimaries, video->colorTransfer);
    return 0;
}
static void scaleCoordinate(int at, int source, int destination, int *index, int *weight) {
    // Pixel-center mapping, clamped at image edges. Eight fractional bits.
    int position = (int)(((int64_t)at * 2 + 1) * source * 128 / destination) - 128;
    if (position < 0) position = 0;
    if (position > (source - 1) * 256) position = (source - 1) * 256;
    *index = position >> 8; *weight = position & 255;
}
static void scalePlane(uint8_t *dst, int stride, int width, int height,
                       const uint8_t *src, int srcStride, int srcWidth, int srcHeight,
                       const uint8_t *rangeMap) {
    if (width == srcWidth && height == srcHeight) {
        for (int y = 0; y < height; y++) {
            uint8_t *out = dst + y * stride;
            const uint8_t *row = src + y * srcStride;
            if (!rangeMap) memcpy(out, row, width);
            else for (int x = 0; x < width; x++) out[x] = rangeMap[row[x]];
        }
        return;
    }
    int columns[1280], weights[1280];
    for (int x = 0; x < width; x++) scaleCoordinate(x, srcWidth, width, &columns[x], &weights[x]);
    for (int y = 0; y < height; y++) {
        int top, weight;
        scaleCoordinate(y, srcHeight, height, &top, &weight);
        const uint8_t *row0 = src + top * srcStride;
        const uint8_t *row1 = src + (top + (top + 1 < srcHeight)) * srcStride;
        for (int x = 0; x < width; x++) {
            int left = columns[x], right = left + (left + 1 < srcWidth), wx = weights[x];
            int a = row0[left] * (256 - wx) + row0[right] * wx;
            int b = row1[left] * (256 - wx) + row1[right] * wx;
            uint8_t value = (uint8_t)((a * (256 - weight) + b * weight + 32768) >> 16);
            dst[y * stride + x] = rangeMap ? rangeMap[value] : value;
        }
    }
}
int h6SoftVideoEncode(H6SoftwareVideo *video, const uint8_t **bytes, size_t *count) {
    if (video) video->stage = "output validation";
    if (!video || !bytes || !count) return AVERROR(EINVAL);
    *bytes = NULL; *count = 0;
    if (!video->fresh) return 0;
    int matrix = colorTag(video->latest->colorspace, x264_colmatrix_names, 15);
    int primaries = colorTag(video->latest->color_primaries, x264_colorprim_names, 13);
    int transfer = colorTag(video->latest->color_trc, x264_transfer_names, 19);
    if (video->encoder && (matrix != video->colorMatrix || primaries != video->colorPrimaries || transfer != video->colorTransfer)) {
        x264_encoder_close(video->encoder); video->encoder = NULL;
        x264_picture_clean(&video->picture); video->pictureAllocated = 0;
    }
    video->colorMatrix = matrix; video->colorPrimaries = primaries; video->colorTransfer = transfer;
    video->stage = "x264 initialization";
    if (!video->encoder && prepareEncoder(video) < 0) return AVERROR(ENOMEM);
    if (h6SoftVideoPrepareDisplay(video) != 1) return AVERROR(EINVAL);
    video->picture.i_pts = video->frame++; video->picture.i_type = X264_TYPE_IDR;
    x264_nal_t *nals = NULL; int nalCount = 0; x264_picture_t output;
    video->stage = "x264 picture encode";
    int size = x264_encoder_encode(video->encoder, &nals, &nalCount, &video->picture, &output);
    video->fresh = 0;
    if (size <= 0 || size > 2 * 1024 * 1024 || !nalCount) return AVERROR_INVALIDDATA;
    video->previewReady = 1;
    *bytes = nals[0].p_payload; *count = (size_t)size;
    return 1;
}
int h6SoftVideoPrepareDisplay(H6SoftwareVideo *video) {
    if (!video || !video->latest || !video->latest->data[0]) return 0;
    video->stage = "display canvas";
    if (!video->pictureAllocated) {
        if (x264_picture_alloc(&video->picture, X264_CSP_I420, 1280, 720) < 0) return AVERROR(ENOMEM);
        video->pictureAllocated = 1;
    }
    video->colorMatrix = colorTag(video->latest->colorspace, x264_colmatrix_names, 15);
    // Preserve the source aspect ratio on a black 720p output canvas.
    int w = 1280, h = (int)((int64_t)video->latest->height * w / video->latest->width) & ~1;
    if (h > 720) { h = 720; w = (int)((int64_t)video->latest->width * h / video->latest->height) & ~1; }
    if (w < 2 || h < 2) return AVERROR(EINVAL);
    int fullRange = frameIsFullRange(video->latest);
    for (int plane = 0; plane < 3; plane++) {
        int shift = plane != 0, width = 1280 >> shift, height = 720 >> shift;
        int drawW = w >> shift, drawH = h >> shift;
        int x = ((1280 - w) / 2 & ~1) >> shift, y = ((720 - h) / 2 & ~1) >> shift;
        uint8_t *dst = video->picture.img.plane[plane]; int stride = video->picture.img.i_stride[plane];
        if (w != 1280 || h != 720) for (int row = 0; row < height; row++) memset(dst + row * stride, plane ? 128 : 16, width);
        scalePlane(dst + y * stride + x, stride, drawW, drawH, video->latest->data[plane],
                   video->latest->linesize[plane], (video->latest->width + shift) >> shift,
                   (video->latest->height + shift) >> shift, fullRange ? video->rangeMap[shift] : NULL);
    }
    video->previewReady = 1;
    return 1;
}
int h6SoftVideoWidth(const H6SoftwareVideo *video) { return video && video->latest ? video->latest->width : 0; }
int h6SoftVideoHeight(const H6SoftwareVideo *video) { return video && video->latest ? video->latest->height : 0; }
const char *h6SoftVideoInputInfo(const H6SoftwareVideo *video) {
    return video && video->inputInfo[0] ? video->inputInfo : "no decoded image";
}
const char *h6SoftVideoOutputInfo(const H6SoftwareVideo *video) {
    return video && video->outputInfo[0] ? video->outputInfo : "encoder pending";
}
const char *h6SoftVideoError(H6SoftwareVideo *video, int error) {
    if (!video) return "codec unavailable";
    char reason[AV_ERROR_MAX_STRING_SIZE];
    av_strerror(error, reason, sizeof(reason));
    snprintf(video->errorInfo, sizeof(video->errorInfo), "%s, %s, %s",
             video->stage ? video->stage : "codec", reason, h6SoftVideoInputInfo(video));
    return video->errorInfo;
}

int h6SoftVideoCopyPreview(H6SoftwareVideo *video, uint8_t *rgba, size_t capacity) {
    if (!video || !video->previewReady || !video->pictureAllocated) return 0;
    const uint8_t *planes[3]={video->picture.img.plane[0],video->picture.img.plane[1],video->picture.img.plane[2]};
    return h6PreviewRGBA(planes, video->picture.img.i_stride, video->colorMatrix, rgba, capacity);
}
