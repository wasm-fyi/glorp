#pragma once

#include <stdint.h>

namespace dmg {

static constexpr int SCREEN_W = 160;
static constexpr int SCREEN_H = 144;
static constexpr int DOTS_PER_LINE = 456;
static constexpr int TOTAL_LINES = 154;

struct FifoPixel {
    uint8_t color = 0;   // 0..3
    uint8_t palette = 0; // 0=BGP/OBP0, 1=OBP1
    bool bg_prio = false;
    bool valid = false;
};

template <int N = 16>
struct PixelFifo {
    FifoPixel buf[N]{};
    int head = 0;
    int count = 0;

    void clear() {
        head = 0;
        count = 0;
    }

    bool empty() const { return count == 0; }
    int size() const { return count; }

    void push(const FifoPixel& p) {
        if (count >= N) return;
        int tail = (head + count) & (N - 1);
        buf[tail] = p;
        count++;
    }

    FifoPixel pop() {
        if (count == 0) return {};
        FifoPixel p = buf[head];
        head = (head + 1) & (N - 1);
        count--;
        return p;
    }

    FifoPixel& at(int idx) {
        return buf[(head + idx) & (N - 1)];
    }
};

struct OamSprite {
    uint8_t y = 0;
    uint8_t x = 0;
    uint8_t tile = 0;
    uint8_t attr = 0;
    uint8_t oam_idx = 0;
    bool fetched = false;
};

enum class FetchStep : uint8_t {
    TILE_0 = 0,
    TILE_1,
    DATA_LO_0,
    DATA_LO_1,
    DATA_HI_0,
    DATA_HI_1,
    PUSH,
};

struct DmgPpu {
    uint8_t vram[8192]{};
    uint8_t oam[160]{};
    uint8_t fb_shade[SCREEN_W * SCREEN_H]{};
    uint32_t fb_rgba[SCREEN_W * SCREEN_H]{};

    // Hardware registers
    uint8_t lcdc = 0x91;
    uint8_t stat = 0x00;
    uint8_t scy = 0;
    uint8_t scx = 0;
    uint8_t ly = 0;
    uint8_t lyc = 0;
    uint8_t bgp = 0xE4;
    uint8_t obp0 = 0xE4;
    uint8_t obp1 = 0xD2;
    uint8_t wy = 0;
    uint8_t wx = 0;

    // Dot-level PPU state machine
    int dot = 0;
    uint8_t mode = 2; // 0=HBlank, 1=VBlank, 2=OAM, 3=Transfer
    bool prev_stat_irq_line = false;
    uint32_t stat_irqs = 0;
    uint32_t vblank_irqs = 0;
    uint32_t hblank_irqs = 0;
    uint32_t lyc_irqs = 0;
    uint32_t oam_irqs = 0;
    uint32_t obj_stall_dots = 0;
    uint16_t mode3_dots[SCREEN_H]{};

    // Scanline OAM buffer (max 10 sprites)
    OamSprite line_sprites[10]{};
    int num_line_sprites = 0;

    // Dual 16-entry pixel FIFOs
    PixelFifo<16> bg_fifo{};
    PixelFifo<16> obj_fifo{};

    // Mode 3 transfer & fetcher state
    int lx = 0;
    int scx_discard = 0;
    bool wy_latched = false;
    bool window_active = false;
    uint8_t win_line_counter = 0;

    FetchStep bg_step = FetchStep::TILE_0;
    uint8_t fetcher_x = 0;
    uint8_t fetched_tile = 0;
    uint8_t fetched_lo = 0;
    uint8_t fetched_hi = 0;

    // Sprite fetch stall state
    bool fetching_obj = false;
    int active_sprite_idx = -1;
    int obj_fetch_dots = 0;

    using RasterHook = void (*)(DmgPpu& ppu, uint8_t ly, int dot, void* ctx);
    RasterHook raster_hook = nullptr;
    void* hook_ctx = nullptr;

    void reset();
    void stepDot();
    void runFrame();
    void packRgbaSimd();

private:
    void enterScanline(uint8_t new_ly);
    void updateStatLine();
    void scanOamDot();
    void stepMode3Dot();
    void stepBgFetcher();
    void mergeSpritePixels(const OamSprite& spr);
};

} // namespace dmg
