#include "ppu.hpp"
#include <wasm_simd128.h>
#include <string.h>

namespace dmg {

static inline uint8_t mapDmgShade(uint8_t pal, uint8_t color_idx) {
    return (pal >> ((color_idx & 3) * 2)) & 3;
}

void DmgPpu::reset() {
    memset(vram, 0, sizeof(vram));
    memset(oam, 0, sizeof(oam));
    memset(fb_shade, 0, sizeof(fb_shade));
    memset(fb_rgba, 0, sizeof(fb_rgba));
    memset(mode3_dots, 0, sizeof(mode3_dots));

    lcdc = 0x91;
    stat = 0x00;
    scy = 0;
    scx = 0;
    ly = 0;
    lyc = 0;
    bgp = 0xE4;
    obp0 = 0xE4;
    obp1 = 0xD2;
    wy = 0;
    wx = 0;

    dot = 0;
    mode = 2;
    prev_stat_irq_line = false;
    stat_irqs = 0;
    vblank_irqs = 0;
    hblank_irqs = 0;
    lyc_irqs = 0;
    oam_irqs = 0;
    obj_stall_dots = 0;

    num_line_sprites = 0;
    bg_fifo.clear();
    obj_fifo.clear();
    lx = 0;
    scx_discard = 0;
    wy_latched = false;
    window_active = false;
    win_line_counter = 0;
    bg_step = FetchStep::TILE_0;
    fetcher_x = 0;
    fetching_obj = false;
    active_sprite_idx = -1;
    obj_fetch_dots = 0;
}

void DmgPpu::updateStatLine() {
    bool lyc_match = (ly == lyc);
    if (lyc_match) stat |= 0x04;
    else stat &= ~0x04;
    stat = (stat & ~0x03) | (mode & 0x03);

    bool line = false;
    if ((stat & 0x40) && lyc_match) {
        line = true;
    }
    if ((stat & 0x20) && mode == 2) {
        line = true;
    }
    if ((stat & 0x10) && mode == 1) {
        line = true;
    }
    if ((stat & 0x08) && mode == 0) {
        line = true;
    }

    // DMG STAT blocking: interrupt fires ONLY on rising edge 0 -> 1
    if (line && !prev_stat_irq_line) {
        stat_irqs++;
        if (lyc_match && (stat & 0x40)) lyc_irqs++;
        if (mode == 2 && (stat & 0x20)) oam_irqs++;
        if (mode == 0 && (stat & 0x08)) hblank_irqs++;
    }
    prev_stat_irq_line = line;
}

void DmgPpu::enterScanline(uint8_t new_ly) {
    ly = new_ly;
    dot = 0;
    num_line_sprites = 0;
    bg_fifo.clear();
    obj_fifo.clear();
    lx = 0;
    window_active = false;
    fetching_obj = false;
    active_sprite_idx = -1;
    obj_fetch_dots = 0;
    bg_step = FetchStep::TILE_0;
    fetcher_x = 0;

    if (ly == 0) {
        wy_latched = false;
        win_line_counter = 0;
    }
    if (ly < SCREEN_H) {
        if (ly == wy && (lcdc & 0x20)) {
            wy_latched = true;
        }
        mode = 2;
    } else {
        mode = 1;
        if (ly == SCREEN_H) {
            vblank_irqs++;
        }
    }
    updateStatLine();
}

void DmgPpu::scanOamDot() {
    // 2 dots per OAM entry (dots 0..79 scan entries 0..39)
    if ((dot & 1) == 0) {
        int entry = dot >> 1;
        if (entry < 40 && num_line_sprites < 10) {
            uint8_t sy = oam[entry * 4 + 0];
            uint8_t sx = oam[entry * 4 + 1];
            uint8_t tile = oam[entry * 4 + 2];
            uint8_t attr = oam[entry * 4 + 3];
            int sprite_h = (lcdc & 0x04) ? 16 : 8;
            int line = static_cast<int>(ly) + 16;
            if (line >= sy && line < sy + sprite_h) {
                line_sprites[num_line_sprites++] = OamSprite{
                    sy, sx, tile, attr, static_cast<uint8_t>(entry), false
                };
            }
        }
    }
}

void DmgPpu::stepBgFetcher() {
    switch (bg_step) {
        case FetchStep::TILE_0: {
            uint16_t map_base;
            uint8_t map_x, map_y;
            if (window_active) {
                map_base = (lcdc & 0x40) ? 0x1C00 : 0x1800;
                map_x = fetcher_x & 31;
                map_y = (win_line_counter >> 3) & 31;
            } else {
                map_base = (lcdc & 0x08) ? 0x1C00 : 0x1800;
                map_x = ((scx >> 3) + fetcher_x) & 31;
                map_y = ((ly + scy) >> 3) & 31;
            }
            fetched_tile = vram[map_base + map_y * 32 + map_x];
            bg_step = FetchStep::TILE_1;
            break;
        }
        case FetchStep::TILE_1:
            bg_step = FetchStep::DATA_LO_0;
            break;
        case FetchStep::DATA_LO_0: {
            uint8_t fine_y = window_active ? (win_line_counter & 7) : ((ly + scy) & 7);
            uint16_t tile_addr;
            if (lcdc & 0x10) {
                tile_addr = static_cast<uint16_t>(fetched_tile) * 16 + fine_y * 2;
            } else {
                int8_t signed_id = static_cast<int8_t>(fetched_tile);
                tile_addr = static_cast<uint16_t>(0x1000 + signed_id * 16 + fine_y * 2);
            }
            fetched_lo = vram[tile_addr & 0x1FFF];
            bg_step = FetchStep::DATA_LO_1;
            break;
        }
        case FetchStep::DATA_LO_1:
            bg_step = FetchStep::DATA_HI_0;
            break;
        case FetchStep::DATA_HI_0: {
            uint8_t fine_y = window_active ? (win_line_counter & 7) : ((ly + scy) & 7);
            uint16_t tile_addr;
            if (lcdc & 0x10) {
                tile_addr = static_cast<uint16_t>(fetched_tile) * 16 + fine_y * 2 + 1;
            } else {
                int8_t signed_id = static_cast<int8_t>(fetched_tile);
                tile_addr = static_cast<uint16_t>(0x1000 + signed_id * 16 + fine_y * 2 + 1);
            }
            fetched_hi = vram[tile_addr & 0x1FFF];
            bg_step = FetchStep::DATA_HI_1;
            break;
        }
        case FetchStep::DATA_HI_1:
            bg_step = FetchStep::PUSH;
            break;
        case FetchStep::PUSH:
            if (bg_fifo.size() <= 8) {
                for (int bit = 7; bit >= 0; bit--) {
                    uint8_t c = (((fetched_hi >> bit) & 1) << 1) | ((fetched_lo >> bit) & 1);
                    bg_fifo.push(FifoPixel{c, 0, false, true});
                }
                fetcher_x++;
                bg_step = FetchStep::TILE_0;
            }
            break;
    }
}

void DmgPpu::mergeSpritePixels(const OamSprite& spr) {
    bool size_8x16 = (lcdc & 0x04) != 0;
    int sprite_h = size_8x16 ? 16 : 8;
    int row = (static_cast<int>(ly) + 16) - spr.y;
    if (spr.attr & 0x40) {
        row = sprite_h - 1 - row; // Y-flip
    }
    uint8_t tile_idx = size_8x16 ? (spr.tile & 0xFE) : spr.tile;
    if (row >= 8) {
        tile_idx += 1;
        row -= 8;
    }
    uint16_t addr = static_cast<uint16_t>(tile_idx) * 16 + row * 2;
    uint8_t lo = vram[addr & 0x1FFF];
    uint8_t hi = vram[(addr + 1) & 0x1FFF];

    // Pad obj_fifo to 8 entries with transparent pixels
    while (obj_fifo.size() < 8) {
        obj_fifo.push(FifoPixel{0, 0, false, false});
    }

    bool xflip = (spr.attr & 0x20) != 0;
    uint8_t pal = (spr.attr & 0x10) ? 1 : 0;
    bool bg_prio = (spr.attr & 0x80) != 0;

    for (int px = 0; px < 8; px++) {
        // Handle off-screen left clipping (spr.x < 8)
        int screen_px = static_cast<int>(spr.x) - 8 + px;
        if (screen_px < lx) continue;
        int fifo_slot = screen_px - lx;
        if (fifo_slot >= 8) continue;

        int bit = xflip ? px : (7 - px);
        uint8_t c = (((hi >> bit) & 1) << 1) | ((lo >> bit) & 1);
        if (c == 0) continue; // Transparent sprite pixel never overwrites

        FifoPixel& dst = obj_fifo.at(fifo_slot);
        if (!dst.valid || dst.color == 0) {
            dst = FifoPixel{c, pal, bg_prio, true};
        }
    }
}

void DmgPpu::stepMode3Dot() {
    // Check window activation trigger (LCDC.5 + WY matched + LX + 7 >= WX)
    if (!window_active && (lcdc & 0x20) && wy_latched && (lx + 7 >= static_cast<int>(wx))) {
        window_active = true;
        bg_fifo.clear();
        fetcher_x = 0;
        bg_step = FetchStep::TILE_0;
        scx_discard = 0;
    }

    // Check if any scanned sprite starts at current LX (unless already fetching)
    if (!fetching_obj && (lcdc & 0x02)) {
        for (int i = 0; i < num_line_sprites; i++) {
            if (!line_sprites[i].fetched && static_cast<int>(line_sprites[i].x) <= lx + 8) {
                fetching_obj = true;
                active_sprite_idx = i;
                obj_fetch_dots = 6; // 6-dot OBJ fetch stall
                break;
            }
        }
    }

    if (fetching_obj) {
        obj_stall_dots++;
        obj_fetch_dots--;
        if (obj_fetch_dots <= 0) {
            OamSprite& spr = line_sprites[active_sprite_idx];
            spr.fetched = true;
            mergeSpritePixels(spr);
            fetching_obj = false;
            active_sprite_idx = -1;
        }
        return;
    }

    // Advance BG fetcher every dot (tries to keep >= 8 pixels in BG FIFO)
    stepBgFetcher();

    // Shift out 1 pixel if BG FIFO has > 8 pixels (or window just started and FIFO > 0)
    if (bg_fifo.size() > 8) {
        FifoPixel bg_px = bg_fifo.pop();
        if (scx_discard > 0) {
            scx_discard--;
            return;
        }

        uint8_t final_shade = (lcdc & 0x01) ? mapDmgShade(bgp, bg_px.color) : 0;
        if ((lcdc & 0x02) && !obj_fifo.empty()) {
            FifoPixel obj_px = obj_fifo.pop();
            if (obj_px.valid && obj_px.color != 0) {
                bool bg_wins = obj_px.bg_prio && (lcdc & 0x01) && (bg_px.color != 0);
                if (!bg_wins) {
                    uint8_t opal = obj_px.palette ? obp1 : obp0;
                    final_shade = mapDmgShade(opal, obj_px.color);
                }
            }
        }

        if (lx < SCREEN_W && ly < SCREEN_H) {
            fb_shade[ly * SCREEN_W + lx] = final_shade;
        }
        lx++;

        if (lx >= SCREEN_W) {
            if (window_active) {
                win_line_counter++;
            }
            mode3_dots[ly] = static_cast<uint16_t>(dot - 80);
            mode = 0;
            updateStatLine();
        }
    }
}

void DmgPpu::stepDot() {
    if (raster_hook) {
        raster_hook(*this, ly, dot, hook_ctx);
    }

    if (ly < SCREEN_H) {
        if (mode == 2) {
            scanOamDot();
            if (dot == 79) {
                mode = 3;
                scx_discard = scx & 7;
                updateStatLine();
            }
        } else if (mode == 3) {
            stepMode3Dot();
        }
    }

    dot++;
    if (dot >= DOTS_PER_LINE) {
        uint8_t next_ly = static_cast<uint8_t>((ly + 1) % TOTAL_LINES);
        enterScanline(next_ly);
    }
}

void DmgPpu::runFrame() {
    enterScanline(0);
    for (int l = 0; l < TOTAL_LINES; l++) {
        for (int d = 0; d < DOTS_PER_LINE; d++) {
            stepDot();
        }
    }
    packRgbaSimd();
}

void DmgPpu::packRgbaSimd() {
    // Classic DMG olive-green 4-shade RGBA palette lookup vectorized via simd128
    static constexpr uint32_t DMG_COLORS[4] = {
        0xFFE0F8D0u, // Shade 0 (lightest)
        0xFF88C070u, // Shade 1
        0xFF346856u, // Shade 2
        0xFF081820u, // Shade 3 (darkest)
    };
    const v128_t c0 = wasm_i32x4_splat(static_cast<int32_t>(DMG_COLORS[0]));
    const v128_t c1 = wasm_i32x4_splat(static_cast<int32_t>(DMG_COLORS[1]));
    const v128_t c2 = wasm_i32x4_splat(static_cast<int32_t>(DMG_COLORS[2]));
    const v128_t c3 = wasm_i32x4_splat(static_cast<int32_t>(DMG_COLORS[3]));
    const v128_t v_one = wasm_i32x4_splat(1);
    const v128_t v_two = wasm_i32x4_splat(2);
    const v128_t v_three = wasm_i32x4_splat(3);

    constexpr int TOTAL_PX = SCREEN_W * SCREEN_H;
    for (int i = 0; i < TOTAL_PX; i += 4) {
        v128_t sh = wasm_i32x4_make(
            fb_shade[i + 0], fb_shade[i + 1], fb_shade[i + 2], fb_shade[i + 3]);
        v128_t out = c0;
        out = wasm_v128_bitselect(c1, out, wasm_i32x4_eq(sh, v_one));
        out = wasm_v128_bitselect(c2, out, wasm_i32x4_eq(sh, v_two));
        out = wasm_v128_bitselect(c3, out, wasm_i32x4_eq(sh, v_three));
        wasm_v128_store(&fb_rgba[i], out);
    }
}

} // namespace dmg
