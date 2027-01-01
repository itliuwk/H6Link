// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <math.h>

typedef struct {
    double width, height, top, left, bottom, right;
    int rotated;
} H6FullscreenLayout;
typedef struct {
    double x, y, width, height, closeX, closeY, closeSize;
} H6FullscreenContent;

// Fullscreen requests system landscape. Keep a clockwise canvas fallback while
// that request is pending or rejected; the connection page returns to portrait.
static inline int h6FullscreenLayout(double width, double height, double top, double left,
                                    double bottom, double right, H6FullscreenLayout *out) {
    if (!out || !isfinite(width) || !isfinite(height) || width <= 0 || height <= 0 ||
        !isfinite(top) || !isfinite(left) || !isfinite(bottom) || !isfinite(right) ||
        top < 0 || left < 0 || bottom < 0 || right < 0 ||
        top + bottom >= height || left + right >= width) return 0;
    if (height > width)
        *out = (H6FullscreenLayout){height, width, right, top, left, bottom, 1};
    else
        *out = (H6FullscreenLayout){width, height, top, left, bottom, right, 0};
    return 1;
}

// Keep the full 16:9 picture inside the landscape safe area. A 56pt rail
// separates the close button from CarPlay's clock/dock and leaves a small gap.
// Both rectangles use the canvas's coordinates, including the portrait fallback.
static inline int h6FullscreenContent(const H6FullscreenLayout *layout, H6FullscreenContent *out) {
    if (!layout || !out || !isfinite(layout->width) || !isfinite(layout->height) ||
        !isfinite(layout->top) || !isfinite(layout->left) ||
        !isfinite(layout->bottom) || !isfinite(layout->right) ||
        layout->top < 0 || layout->left < 0 || layout->bottom < 0 || layout->right < 0) return 0;
    double w=layout->width-layout->left-layout->right, h=layout->height-layout->top-layout->bottom;
    if (w <= 56 || h < 44) return 0;
    double scale=fmin((w-56)/1280.0,h/720.0);
    double pictureW=1280*scale, pictureH=720*scale;
    *out=(H6FullscreenContent){layout->left+56+(w-56-pictureW)/2, layout->top+(h-pictureH)/2,
        pictureW,pictureH,layout->left+6,layout->top+fmin(6,(h-44)/2),44};
    return 1;
}
