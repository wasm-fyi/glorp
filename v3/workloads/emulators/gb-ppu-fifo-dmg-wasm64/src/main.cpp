#include "glorp_shim.h"
#include "ppu.hpp"
#include "xxhash.h"
#include <stdint.h>

namespace {

dmg::DmgPpu g_ppu;

struct RasterCtx {
    uint8_t frame_idx = 0;
};

void rasterSplitCallback(dmg::DmgPpu& ppu, uint8_t ly, int dot, void* ctx_ptr) {
    auto* ctx = static_cast<RasterCtx*>(ctx_ptr);
    // Mid-scanline & HBlank raster effects:
    // 1. Wavy SCX water distortion on scanlines 40..95 during Mode 2/HBlank
    if (dot == 4 && ly >= 40 && ly < 96) {
        uint8_t wave = static_cast<uint8_t>(((ly + ctx->frame_idx * 3) & 15));
        uint8_t offset = (wave < 8) ? wave : (15 - wave);
        ppu.scx = static_cast<uint8_t>(ctx->frame_idx * 4 + offset);
    }
    // 2. Mid-scanline SCX write inside Mode 3 at dot 148 on scanline 64
    if (ly == 64 && dot == 148) {
        ppu.scx = static_cast<uint8_t>(ppu.scx + 3);
    }
    // 3. Status bar palette & WX split at LY == 104
    if (ly == 104 && dot == 0) {
        ppu.bgp = 0x1B; // Inverted palette for bottom HUD
        ppu.wx = 15;
    } else if (ly == 0 && dot == 0) {
        ppu.bgp = 0xE4;
        ppu.scx = static_cast<uint8_t>(ctx->frame_idx * 4);
        ppu.wx = 87;
    }
}

void initVramAndOam(dmg::DmgPpu& ppu) {
    // Generate 128 2bpp 8x8 tiles in VRAM (0x0000..0x17FF)
    for (int t = 0; t < 128; t++) {
        for (int row = 0; row < 8; row++) {
            uint8_t lo = static_cast<uint8_t>((t * 17 + row * 31) ^ (row << 3));
            uint8_t hi = static_cast<uint8_t>((t * 29 + row * 13) ^ (t >> 1));
            ppu.vram[t * 16 + row * 2 + 0] = lo;
            ppu.vram[t * 16 + row * 2 + 1] = hi;
        }
    }
    // Populate BG tilemap (0x1800..0x1BFF) & Window tilemap (0x1C00..0x1FFF)
    for (int y = 0; y < 32; y++) {
        for (int x = 0; x < 32; x++) {
            ppu.vram[0x1800 + y * 32 + x] = static_cast<uint8_t>((x * 3 + y * 5) & 0x7F);
            ppu.vram[0x1C00 + y * 32 + x] = static_cast<uint8_t>((x * 7 + y * 2 + 32) & 0x7F);
        }
    }
    // Populate 40 OAM sprites (>10 on several scanlines to test 10-sprite limit + Mode 3 stalls!)
    for (int s = 0; s < 40; s++) {
        uint8_t sy = static_cast<uint8_t>(24 + (s % 12) * 10);
        uint8_t sx = static_cast<uint8_t>(12 + ((s * 23) % 156));
        uint8_t tile = static_cast<uint8_t>((s * 3) & 0x7E);
        uint8_t attr = static_cast<uint8_t>(((s & 1) << 4) | ((s & 2) << 4) | ((s & 4) << 4) | (((s % 5) == 0) ? 0x80 : 0));
        ppu.oam[s * 4 + 0] = sy;
        ppu.oam[s * 4 + 1] = sx;
        ppu.oam[s * 4 + 2] = tile;
        ppu.oam[s * 4 + 3] = attr;
    }
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    g_ppu.reset();
    initVramAndOam(g_ppu);

    // Enable LCD, BG, OBJ (8x16), Window, Tilemap 9800 / Win 9C00, Unsigned tile data 8000
    g_ppu.lcdc = 0xE7;
    // Enable STAT LYC=LY, Mode 2 OAM, and Mode 0 HBlank sources
    g_ppu.stat = 0x68;
    g_ppu.wy = 96;
    g_ppu.wx = 87;
    g_ppu.lyc = 64;
    g_ppu.scy = 12;

    RasterCtx ctx{};
    g_ppu.raster_hook = rasterSplitCallback;
    g_ppu.hook_ctx = &ctx;

    XXH64_state_t* state = XXH64_createState();
    XXH64_reset(state, 0x9E3779B97F4A7C15ULL);

    for (uint8_t f = 0; f < 3; f++) {
        ctx.frame_idx = f;
        g_ppu.lyc = static_cast<uint8_t>(32 + f * 30);
        g_ppu.runFrame();
        XXH64_update(state, g_ppu.fb_rgba, sizeof(g_ppu.fb_rgba));
        XXH64_update(state, g_ppu.mode3_dots, sizeof(g_ppu.mode3_dots));
    }

    uint64_t counters[5] = {
        g_ppu.stat_irqs,
        g_ppu.vblank_irqs,
        g_ppu.hblank_irqs,
        g_ppu.lyc_irqs,
        g_ppu.obj_stall_dots,
    };
    XXH64_update(state, counters, sizeof(counters));
    uint64_t digest = XXH64_digest(state);
    XXH64_freeState(state);
    return digest;
}
