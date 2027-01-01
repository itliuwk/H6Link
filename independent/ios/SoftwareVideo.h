// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stdint.h>
#include <stddef.h>
typedef struct H6SoftwareVideo H6SoftwareVideo;
H6SoftwareVideo *h6SoftVideoCreate(void);
int h6SoftVideoConfigure(H6SoftwareVideo *video, int fps, int crf, int mbps);
void h6SoftVideoDestroy(H6SoftwareVideo *video);
void h6SoftVideoReset(H6SoftwareVideo *video);
// Decodes a complete Annex B picture. Returns decoded count or a negative error.
int h6SoftVideoDecode(H6SoftwareVideo *video, const uint8_t *bytes, size_t count);
// Prepare the display canvas without creating an x264 encoder (local mode).
int h6SoftVideoPrepareDisplay(H6SoftwareVideo *video);
// Encode the latest decoded image as one independent Baseline access unit.
// Output remains valid until the next encode or destroy. Caller copies it.
int h6SoftVideoEncode(H6SoftwareVideo *video, const uint8_t **bytes, size_t *count);
int h6SoftVideoWidth(const H6SoftwareVideo *video);
int h6SoftVideoHeight(const H6SoftwareVideo *video);
// Diagnostic strings belong to the codec and are valid until its next call.
const char *h6SoftVideoInputInfo(const H6SoftwareVideo *video);
const char *h6SoftVideoOutputInfo(const H6SoftwareVideo *video);
const char *h6SoftVideoError(H6SoftwareVideo *video, int error);

// Copy the prepared output canvas to caller-owned 1280x720 RGBA (3686400 bytes).
// Call only on the codec queue. Returns 0 before canvas preparation or after reset.
int h6SoftVideoCopyPreview(H6SoftwareVideo *video, uint8_t *rgba, size_t capacity);
