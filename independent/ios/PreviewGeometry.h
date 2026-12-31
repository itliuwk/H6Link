// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <math.h>
// Map an aspect-fit 1280x720 image. Initial touches in letterboxing are rejected.
// Existing drags may leave the image and are clamped to its nearest edge.
static inline int h6PreviewPoint(double width, double height, double x, double y,
                                 int clamp, unsigned *outX, unsigned *outY) {
    if (!outX || !outY || !isfinite(width) || !isfinite(height) ||
        !isfinite(x) || !isfinite(y) || width <= 0 || height <= 0) return 0;
    double scale=fmin(width/1280.0, height/720.0);
    double w=1280*scale, h=720*scale, left=(width-w)/2, top=(height-h)/2;
    if (!clamp && (x<left || y<top || x>left+w || y>top+h)) return 0;
    double px=(x-left)/scale, py=(y-top)/scale;
    *outX=(unsigned)fmin(1279, fmax(0, px)); *outY=(unsigned)fmin(719, fmax(0, py));
    return 1;
}
