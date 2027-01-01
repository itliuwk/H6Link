// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stdint.h>
#include <stddef.h>
// Limited-range 1280x720 I420 to full-resolution RGBA. Matrix follows encoder VUI.
static inline uint8_t h6PreviewClip(int value) {
    return (uint8_t)(value < 0 ? 0 : value > 255 ? 255 : value);
}
static inline int h6PreviewRGBA(const uint8_t *const planes[3], const int strides[3],
                               int matrix, uint8_t *out, size_t capacity) {
    if (!planes || !strides || !out || capacity < 1280u * 720u * 4u) return 0;
    for (int p = 0; p < 3; p++) if (!planes[p] || strides[p] < (p ? 640 : 1280)) return 0;
    int rv=409, gu=100, gv=208, bu=516; // BT.601, also fallback for unspecified.
    if (matrix == 1) { rv=459; gu=55; gv=136; bu=541; } // BT.709
    else if (matrix == 9 || matrix == 10) { rv=430; gu=48; gv=167; bu=548; } // BT.2020
    for (int y=0; y<720; y++) for (int x=0; x<1280; x++) {
        int yy=planes[0][y*strides[0]+x]-16;
        int u=planes[1][(y/2)*strides[1]+x/2]-128, v=planes[2][(y/2)*strides[2]+x/2]-128;
        uint8_t *pixel=out+4*(y*1280+x);
        pixel[0]=h6PreviewClip((298*yy+rv*v+128)>>8);
        pixel[1]=h6PreviewClip((298*yy-gu*u-gv*v+128)>>8);
        pixel[2]=h6PreviewClip((298*yy+bu*u+128)>>8); pixel[3]=255;
    }
    return 1;
}
