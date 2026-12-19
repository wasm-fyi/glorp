module vga_raster;

import vga_regs;
import vga_hw;

fn ulong fnv64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

// Rasterize CRTC frame (320x200 Mode 13h or 320x240 Mode-X unchained with split-screen)
fn ulong rasterize_frame(vga_regs::VgaState* vga, uint height, bool mode_x) {
    ulong frame_hash = 0xcbf29ce484222325;
    uint stride_words = (uint)vga.crtc_offset * 2; // bytes per plane per line in unchained
    if (stride_words == 0) stride_words = 80;
    uint start_addr = (uint)vga.crtc_start_addr;
    uint line_cmp = (uint)vga.crtc_line_compare;
    uint pan = (uint)(vga.attr_pel_pan & 3);

    for (uint y = 0; y < height; y++) {
        vga.scanlines_drawn++;
        uint line_base;
        if (y <= line_cmp) {
            line_base = start_addr + y * stride_words;
        } else {
            // Split-screen resets address counter to 0 at line_compare
            line_base = (y - line_cmp - 1) * stride_words;
        }

        uint line_acc = 0x811C9DC5;
        for (uint x = 0; x < 320; x++) {
            uint sx = x + pan;
            char color_idx;
            if (!mode_x) {
                // Mode 13h chained linear addressing (320x200)
                uint lin = (y * 320 + x) & 0xFFFF;
                color_idx = vga.vram[lin & 3][lin >> 2];
            } else {
                // Mode-X unchained planar: 4 pixels per byte offset across planes 0..3
                uint plane = sx & 3;
                uint addr = (line_base + (sx >> 2)) & 0xFFFF;
                color_idx = vga.vram[plane][addr];
            }

            // 18-bit DAC RGB lookup
            uint r = (uint)vga.dac_r[color_idx];
            uint g = (uint)vga.dac_g[color_idx];
            uint b = (uint)vga.dac_b[color_idx];
            uint rgb18 = (r << 12) | (g << 6) | b;
            line_acc = (line_acc ^ rgb18) * 16777619;
        }
        frame_hash = fnv64(frame_hash, (ulong)line_acc);
    }
    return frame_hash;
}

// Demo 1: Mode 13h Chained Plasma + Planar Write-Mode 0/3 Sprite & XOR Cursor
fn ulong run_mode13h_demo(vga_regs::VgaState* vga, uint seed) {
    vga_regs::vga_reset(vga, seed);
    // Configure Mode 13h (Chain-4)
    vga_hw::vga_io_write(vga, 0x3C4, 0x04);
    vga_hw::vga_io_write(vga, 0x3C5, 0x0E);
    vga_hw::vga_io_write(vga, 0x3C4, 0x02);
    vga_hw::vga_io_write(vga, 0x3C5, 0x0F);

    // Load rainbow 18-bit DAC palette
    vga_hw::vga_io_write(vga, 0x3C8, 0);
    for (uint i = 0; i < 256; i++) {
        char r = (char)((i < 128 ? i : 255 - i) >> 1);
        char g = (char)(((i * 3) & 255) >> 2);
        char b = (char)(((255 - i) ^ (seed & 0x3F)) >> 2);
        vga_hw::vga_io_write(vga, 0x3C9, r);
        vga_hw::vga_io_write(vga, 0x3C9, g);
        vga_hw::vga_io_write(vga, 0x3C9, b);
    }

    // Render 320x200 plasma field using Chain-4 CPU writes
    for (uint y = 0; y < 200; y++) {
        for (uint x = 0; x < 320; x++) {
            uint v = ((x * 3 + y * 5 + (x ^ y) + seed) >> 1) & 0xFF;
            vga_hw::vga_mem_write(vga, (ushort)(y * 320 + x), (char)v);
        }
    }

    // Switch temporarily to unchained planar ALU XOR mode to draw crosshair overlay
    vga_hw::vga_io_write(vga, 0x3C4, 0x04);
    vga_hw::vga_io_write(vga, 0x3C5, 0x06); // unchained
    vga_hw::vga_io_write(vga, 0x3CE, 0x05);
    vga_hw::vga_io_write(vga, 0x3CF, 0x00); // Write Mode 0
    vga_hw::vga_io_write(vga, 0x3CE, 0x03);
    vga_hw::vga_io_write(vga, 0x3CF, 0x18); // ALU XOR
    vga_hw::vga_io_write(vga, 0x3CE, 0x08);
    vga_hw::vga_io_write(vga, 0x3CF, 0xAA); // alternating bitmask

    for (uint r = 40; r < 160; r++) {
        ushort off = (ushort)(r * 80 + 40);
        vga_hw::vga_mem_read(vga, off); // load 4-plane latches
        vga_hw::vga_mem_write(vga, off, (char)0x55);
    }

    // Restore Chain-4 and scanout
    vga_hw::vga_io_write(vga, 0x3C4, 0x04);
    vga_hw::vga_io_write(vga, 0x3C5, 0x0E);
    return rasterize_frame(vga, 200, false);
}

// Demo 2: Mode-X Unchained 320x240 Page Flipping, Write Mode 1 Latch Blits & Split Screen
fn ulong run_modex_demo(vga_regs::VgaState* vga, uint seed) {
    vga_regs::vga_reset(vga, seed ^ 0x13572468);

    // Unchain Mode-X (SC 0x04 = 0x06, CRTC offset = 40 -> 80 bytes/line/plane)
    vga_hw::vga_io_write(vga, 0x3C4, 0x04);
    vga_hw::vga_io_write(vga, 0x3C5, 0x06);
    vga_hw::vga_io_write(vga, 0x3D4, 0x13);
    vga_hw::vga_io_write(vga, 0x3D5, 40);
    // Split screen HUD at scanline 192
    vga_hw::vga_io_write(vga, 0x3D4, 0x18);
    vga_hw::vga_io_write(vga, 0x3D5, 192);

    // Page 0 at 0x0000..0x4AFF (19200 bytes/plane)
    // Page 1 at 0x5000..0x9AFF
    // HUD at 0x0000..0x0EFF (used when split screen triggers!)
    // Fill HUD strip (top 48 lines at offset 0) with planar patterns
    for (uint p = 0; p < 4; p++) {
        vga_hw::vga_io_write(vga, 0x3C4, 0x02);
        vga_hw::vga_io_write(vga, 0x3C5, (char)(1 << p));
        for (uint y = 0; y < 48; y++) {
            for (uint bx = 0; bx < 80; bx++) {
                char col = (char)((bx * 4 + p + y * 3 + seed) & 0xFF);
                vga_hw::vga_mem_write(vga, (ushort)(y * 80 + bx), col);
            }
        }
    }

    // Draw Page 1 main scene (offset 0x5000) using map_mask multi-plane fills
    for (uint y = 0; y < 192; y++) {
        for (uint p = 0; p < 4; p++) {
            vga_hw::vga_io_write(vga, 0x3C4, 0x02);
            vga_hw::vga_io_write(vga, 0x3C5, (char)(1 << p));
            for (uint bx = 0; bx < 80; bx++) {
                char c = (char)(((bx ^ y) + p * 17 + (seed >> 4)) & 0xFF);
                vga_hw::vga_mem_write(vga, (ushort)(0x5000 + y * 80 + bx), c);
            }
        }
    }

    // Use Write Mode 1 (32-bit latch copy) to blit 4x32 tile block within Page 1 -> Page 2 (0xA000)
    vga_hw::vga_io_write(vga, 0x3C4, 0x02);
    vga_hw::vga_io_write(vga, 0x3C5, 0x0F); // all 4 planes simultaneously
    vga_hw::vga_io_write(vga, 0x3CE, 0x05);
    vga_hw::vga_io_write(vga, 0x3CF, 0x01); // Write Mode 1
    for (uint y = 0; y < 64; y++) {
        for (uint bx = 0; bx < 40; bx++) {
            vga_hw::vga_mem_read(vga, (ushort)(0x5000 + y * 80 + bx));
            vga_hw::vga_mem_write(vga, (ushort)(0xA000 + (y + 32) * 80 + bx + 20), 0);
        }
    }

    // Use Write Mode 3 + Set/Reset + BitMask to stamp monochrome sprite bits
    vga_hw::vga_io_write(vga, 0x3CE, 0x05);
    vga_hw::vga_io_write(vga, 0x3CF, 0x03); // Write Mode 3
    vga_hw::vga_io_write(vga, 0x3CE, 0x00);
    vga_hw::vga_io_write(vga, 0x3CF, 0x0B); // Set/Reset color 0x0B
    vga_hw::vga_io_write(vga, 0x3CE, 0x08);
    vga_hw::vga_io_write(vga, 0x3CF, 0xF0);
    for (uint y = 10; y < 42; y++) {
        ushort dst = (ushort)(0x5000 + y * 80 + (y & 15));
        vga_hw::vga_mem_read(vga, dst);
        vga_hw::vga_mem_write(vga, dst, (char)(0xA5 ^ (char)y));
    }

    // Test Read Mode 1 Color Compare across Page 1
    vga_hw::vga_io_write(vga, 0x3CE, 0x05);
    vga_hw::vga_io_write(vga, 0x3CF, 0x08); // Read Mode 1
    vga_hw::vga_io_write(vga, 0x3CE, 0x02);
    vga_hw::vga_io_write(vga, 0x3CF, 0x05); // compare color 5
    vga_hw::vga_io_write(vga, 0x3CE, 0x07);
    vga_hw::vga_io_write(vga, 0x3CF, 0x0F); // all planes care
    ulong rm1_acc = 0;
    for (uint i = 0; i < 256; i++) {
        rm1_acc = fnv64(rm1_acc, (ulong)vga_hw::vga_mem_read(vga, (ushort)(0x5000 + i * 17)));
    }

    // Page flip to 0x5000 + smooth pel pan = 2
    vga_hw::vga_io_write(vga, 0x3D4, 0x0C);
    vga_hw::vga_io_write(vga, 0x3D5, 0x50);
    vga_hw::vga_io_write(vga, 0x3D4, 0x0D);
    vga_hw::vga_io_write(vga, 0x3D5, 0x00);
    vga_hw::vga_io_write(vga, 0x3C0, 0x13);
    vga_hw::vga_io_write(vga, 0x3C0, 0x02);

    ulong h = rasterize_frame(vga, 240, true);
    h = fnv64(h, rm1_acc);
    return h;
}
