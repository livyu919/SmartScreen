#pragma once
#include <stddef.h>
#include <math.h>

// Indices refer to composed characters. Only the extraction step uses UTF-16.
typedef struct { double x; size_t offset; } SSGlyphStop;
typedef struct { size_t row, glyph; } SSMark;
typedef struct { SSMark start, end; } SSSpan;

static inline int SSMarkBefore(SSMark a, SSMark b) {
    return a.row == b.row ? a.glyph < b.glyph : a.row < b.row;
}
static inline int SSMarkEqual(SSMark a, SSMark b) {
    return a.row == b.row && a.glyph == b.glyph;
}
static inline SSSpan SSBetween(SSMark a, SSMark b) {
    if (SSMarkBefore(b,a)) return (SSSpan){b,a};
    return (SSSpan){a,b};
}
static inline size_t SSGlyphAt(const SSGlyphStop *stops, size_t count, double x) {
    if (!count || x <= 0) return 0;
    if (x >= 1) return count-1;
    size_t lo = 0, hi = count;
    while (lo+1 < hi) {
        size_t mid = lo + (hi-lo)/2;
        if (stops[mid].x <= x) lo = mid;
        else hi = mid;
    }
    return lo;
}
// [first, limit) includes both characters under the moving handles.
static inline int SSRowPart(SSSpan span, size_t row, size_t count, size_t *first, size_t *limit) {
    if (!count || row < span.start.row || row > span.end.row) return 0;
    *first = row == span.start.row ? span.start.glyph : 0;
    *limit = row == span.end.row ? span.end.glyph+1 : count;
    return *first < *limit && *limit <= count;
}
static inline double SSBound(double value, double low, double high) {
    return fmax(low, fmin(high,value));
}
static inline double SSMenuY(double top, double bottom, double height, double safeTop, double safeBottom) {
    double above = top - height - 14;
    double below = bottom + 14;
    if (above >= safeTop) return SSBound(above,safeTop,safeBottom-height);
    if (below+height <= safeBottom) return fmax(safeTop,below);
    return top-safeTop >= safeBottom-bottom ? safeTop : fmax(safeTop,safeBottom-height);
}
