// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <math.h>
// Map a 1280x720 image, aspect fit inline or stretched to the full-screen bounds.
// Reject initial touches outside the image; clamp existing drags to its edge.
static inline int h6PreviewPointWithMode(double width, double height, double x, double y,
                                 int clamp, int fillBounds, unsigned *outX, unsigned *outY) {
    if (!outX || !outY || !isfinite(width) || !isfinite(height) ||
        !isfinite(x) || !isfinite(y) || width <= 0 || height <= 0) return 0;
    double scale=fmin(width/1280.0, height/720.0);
    double w=fillBounds ? width : 1280*scale, h=fillBounds ? height : 720*scale;
    double left=(width-w)/2, top=(height-h)/2;
    if (!clamp && (x<left || y<top || x>left+w || y>top+h)) return 0;
    double px=(x-left)*1280/w, py=(y-top)*720/h;
    *outX=(unsigned)fmin(1279, fmax(0, px)); *outY=(unsigned)fmin(719, fmax(0, py));
    return 1;
}
static inline int h6PreviewPoint(double width, double height, double x, double y,
                                 int clamp, unsigned *outX, unsigned *outY) {
    return h6PreviewPointWithMode(width,height,x,y,clamp,0,outX,outY);
}
