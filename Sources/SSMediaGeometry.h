#pragma once
#include <math.h>

// Use normalized bounds of the visible crop, never the size of an offscreen asset.
static inline int SSPhotoCandidate(double x, double y, double w, double h,
                                   double screenW, double screenH, int viewer, int directBitmap) {
    if (!(screenW > 0 && screenH > 0 && w >= 64 && h >= 48)) return 0;
    double width = w/screenW, height = h/screenH;
    double dx = fabs((x+w*.5)/screenW-.5), dy = fabs((y+h*.5)/screenH-.5);
    if (width > 1.001 || height > 1.001 || dx > .21 || dy > .24) return 0;
    if (viewer) return (width >= .56 || height >= .54) && width*height >= .075;
    return directBitmap && dx <= .12 && dy <= .16 && (width >= .80 || height >= .76)
        && width*height >= .17;
}

static inline int SSDuplicatePhoto(double a, double b, double intersection) {
    return a > 0 && b > 0 && intersection >= .94 * fmax(a,b);
}

static inline int SSValidPixelCrop(double left, double top, double width, double height,
                                  double imageW, double imageH) {
    return left >= 0 && top >= 0 && width >= 1 && height >= 1 &&
        left+width <= imageW && top+height <= imageH;
}
