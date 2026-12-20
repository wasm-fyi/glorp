#include "ass_parser.hpp"
#include "edge_rasterizer.hpp"
#include "span_compositor.hpp"
#include "glorp_shim.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static const char* kAssScript =
    "[Script Info]\n"
    "Title: Glorp ASS Karaoke & Clip Test\n"
    "PlayResX: 320\n"
    "PlayResY: 180\n"
    "\n"
    "[V4+ Styles]\n"
    "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n"
    "Style: Karaoke,Sans,24,&H0038E8FF,&H00FFFFFF,&H00201030,&HA0000000,1,0,0,0,100,100,0,0,1,2.2,2.5,2,12,12,16,1\n"
    "Style: Title,Sans,20,&H00F8D040,&H00FFFFFF,&H00181828,&H90000000,1,0,0,0,100,100,0,0,1,1.8,2.0,8,12,12,14,1\n"
    "Style: VectorHUD,Sans,18,&H2040D090,&H00FFFFFF,&H00102820,&H80000000,0,0,0,0,100,100,0,0,1,1.5,1.5,7,8,8,8,1\n"
    "\n"
    "[Events]\n"
    "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
    "Dialogue: 0,0:00:00.10,0:00:04.50,VectorHUD,,0,0,0,,{\\pos(16,16)\\p1\\1c&H3048E0A0&\\3c&H00103020&\\bord1.8\\shad2\\blur1}m 0 0 l 288 0 b 296 0 296 24 288 24 l 0 24 b -8 24 -8 0 0 0 c{\\p0}\n"
    "Dialogue: 1,0:00:00.20,0:00:04.20,Title,,0,0,0,,{\\move(160,34,160,30,100,900)\\clip(24,10,296,62)\\1c&H00FFF090&\\blur1}GLORP SUB!\n"
    "Dialogue: 2,0:00:00.00,0:00:04.80,Karaoke,,0,0,0,,{\\an2\\kf65}WA{\\kf55}SM {\\kf70}AS{\\kf60}S-{\\k45}2D {\\ko60}FX!\n"
    "Dialogue: 3,0:00:00.50,0:00:04.00,VectorHUD,,0,0,0,,{\\pos(28,88)\\clip(m 16 70 l 304 70 l 290 132 l 30 132)\\1c&H20FF68C0&\\3c&H00201028&\\bord1.5\\shad2.0\\p1}m 10 20 b 35 -12 75 48 110 14 b 145 -18 190 46 238 12 l 248 26 b 192 58 142 0 108 30 b 70 62 32 8 10 34 c{\\p0}\n";

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    ass::Script script;
    ass::parse_ass_script(kAssScript, &script);

    static const int32_t kFrameTimesCs[4] = { 40, 125, 225, 345 };
    uint64_t h = glorp_fnv1a64_init();

    for (int32_t fi = 0; fi < 4; fi++) {
        ass::VideoFrame vf;
        ass::init_video_frame(&vf, 320, 180, kFrameTimesCs[fi]);
        uint64_t spans = ass::render_ass_frame(&vf, script, kFrameTimesCs[fi]);
        h = glorp_fnv1a64_u64(h, spans);

        // Hash frame RGBA pixels (strided + channel sums for full sensitivity)
        uint64_t r_sum = 0, g_sum = 0, b_sum = 0;
        const int32_t npix = vf.width * vf.height;
        for (int32_t i = 0; i < npix; i++) {
            uint8_t r = vf.rgba[i * 4 + 0];
            uint8_t g = vf.rgba[i * 4 + 1];
            uint8_t b = vf.rgba[i * 4 + 2];
            r_sum += r;
            g_sum += g;
            b_sum += b;
            if ((i & 7) == 0) {
                uint32_t px = (uint32_t)r | ((uint32_t)g << 8) | ((uint32_t)b << 16);
                h = glorp_fnv1a64_u64(h, px);
            }
        }
        h = glorp_fnv1a64_u64(h, r_sum);
        h = glorp_fnv1a64_u64(h, g_sum);
        h = glorp_fnv1a64_u64(h, b_sum);
    }

    return h;
}
