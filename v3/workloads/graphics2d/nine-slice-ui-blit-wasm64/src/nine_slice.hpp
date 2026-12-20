#pragma once

#include <stdint.h>

namespace nineslice {

struct Rect {
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
};

enum class EdgeMode : uint8_t {
    None = 0,
    Stretch = 1,
    Tile = 2,
    TileFit = 3
};

struct Insets {
    int left = 0;
    int top = 0;
    int right = 0;
    int bottom = 0;
};

struct Surface {
    int w = 0;
    int h = 0;
    uint8_t* rgba = nullptr; // premultiplied RGBA8
};

struct NineSliceSpec {
    Surface src;
    Insets insets;
    EdgeMode horizMode = EdgeMode::Stretch;
    EdgeMode vertMode = EdgeMode::Stretch;
    EdgeMode centerMode = EdgeMode::Stretch;
    uint8_t tintR = 255;
    uint8_t tintG = 255;
    uint8_t tintB = 255;
    uint8_t tintA = 255;
};

void computeGrid(
    const Rect& srcRect,
    const Rect& dstRect,
    const Insets& insets,
    Rect outSrc[9],
    Rect outDst[9]
);

void blitNineSlice(
    Surface& dst,
    const Rect& scissor,
    const Rect& dstRect,
    const NineSliceSpec& spec
);

} // namespace nineslice
