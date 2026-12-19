#pragma once
#include "ass_parser.hpp"
#include "edge_rasterizer.hpp"
#include <stdint.h>

namespace ass {

struct VideoFrame {
    int32_t width;
    int32_t height;
    uint8_t* rgba; // width * height * 4
};

void init_video_frame(VideoFrame* vf, int32_t w, int32_t h, int32_t time_cs);

// Blend an RLE coverage mask with solid RGBA color over a horizontal clip range [clip_x0, clip_x1)
void composite_rle_solid_simd(VideoFrame* vf, const RleImage& rle, Color col,
                              int32_t clip_x0, int32_t clip_x1);

// Render full ASS script frame at timestamp time_cs into VideoFrame
uint64_t render_ass_frame(VideoFrame* vf, const Script& script, int32_t time_cs);

} // namespace ass
