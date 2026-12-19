const std = @import("std");
const ppu_mod = @import("ppu.zig");

const GbaPpu = ppu_mod.GbaPpu;
var ppu: GbaPpu = .{};

inline fn writePal16(p: *GbaPpu, idx: usize, val: u16) void {
    const off = (idx & 0x1FF) * 2;
    p.pal[off] = @truncate(val);
    p.pal[off + 1] = @truncate(val >> 8);
}

inline fn writeVram16(p: *GbaPpu, byte_off: usize, val: u16) void {
    const off = byte_off & 0x1FFFF;
    if (off + 1 >= ppu_mod.VRAM_SIZE) return;
    p.vram[off] = @truncate(val);
    p.vram[off + 1] = @truncate(val >> 8);
}

inline fn writeOam16(p: *GbaPpu, idx: usize, val: u16) void {
    const off = (idx * 2) & (ppu_mod.OAM_SIZE - 2);
    p.oam[off] = @truncate(val);
    p.oam[off + 1] = @truncate(val >> 8);
}

fn initSceneAssets(p: *GbaPpu) void {
    p.reset();

    // Populate 256 BG + 256 OBJ BGR555 palette entries
    for (0..256) |i| {
        const r: u16 = @truncate((i * 7 + 3) & 0x1F);
        const g: u16 = @truncate((i * 11 + 5) & 0x1F);
        const b: u16 = @truncate((i * 5 + 13) & 0x1F);
        writePal16(p, i, r | (g << 5) | (b << 10));

        const or_c: u16 = @truncate((i * 13 + 9) & 0x1F);
        const og_c: u16 = @truncate((i * 3 + 17) & 0x1F);
        const ob_c: u16 = @truncate((i * 9 + 1) & 0x1F);
        writePal16(p, 256 + i, or_c | (og_c << 5) | (ob_c << 10));
    }

    // Generate 64 4bpp tiles in char_base 0 (0x0000) and 64 8bpp tiles in char_base 1 (0x4000)
    for (0..64) |t| {
        for (0..8) |py| {
            for (0..4) |px_pair| {
                const c0: u8 = @truncate(((t + py + px_pair * 2) % 15) + 1);
                const c1: u8 = @truncate(((t * 3 + py + px_pair * 2 + 1) % 15) + 1);
                const idx0 = if (((t + py + px_pair) & 3) == 0) @as(u8, 0) else c0;
                p.vram[t * 32 + py * 4 + px_pair] = idx0 | (c1 << 4);
            }
            for (0..8) |px| {
                const pix: u8 = if (((px ^ py ^ t) & 7) == 0) 0 else @truncate(((t * 5 + px * 3 + py * 7) % 250) + 1);
                p.vram[0x4000 + t * 64 + py * 8 + px] = pix;
            }
        }
    }

    // Generate 64x64 4bpp tilemap for BG0 at map_base 24 (0xC000) and 32x32 maps for BG1..BG3
    for (0..4) |blk| {
        const blk_base = 0xC000 + blk * 0x800;
        for (0..32) |ty| {
            for (0..32) |tx| {
                const tid: u16 = @truncate((tx * 3 + ty * 5 + blk) & 0x3F);
                const hf: u16 = @as(u16, @truncate((tx ^ ty) & 1)) << 10;
                const vf: u16 = @as(u16, @truncate((tx + ty) & 1)) << 11;
                const palb: u16 = @as(u16, @truncate((tx + blk) & 0x0F)) << 12;
                writeVram16(p, blk_base + (ty * 32 + tx) * 2, tid | hf | vf | palb);
            }
        }
    }

    // BG1 32x32 map at map_base 28 (0xE000), BG2 8bpp affine 32x32 map at map_base 29 (0xE800)
    for (0..32) |ty| {
        for (0..32) |tx| {
            const tid: u16 = @truncate((tx + ty * 2 + 7) & 0x3F);
            const palb: u16 = @as(u16, @truncate((ty + 3) & 0x0F)) << 12;
            writeVram16(p, 0xE000 + (ty * 32 + tx) * 2, tid | palb);
            p.vram[0xE800 + ty * 32 + tx] = @truncate((tx * 7 + ty * 11) & 0x3F);
            p.vram[0xF000 + ty * 32 + tx] = @truncate((tx * 13 + ty * 5) & 0x3F);
        }
    }

    // Populate OBJ VRAM (0x10000..0x17FFF) with 4bpp & 8bpp sprite patterns
    for (0..64) |t| {
        for (0..8) |py| {
            for (0..4) |px_pair| {
                const c0: u8 = @truncate(((t * 2 + py + px_pair) % 15) + 1);
                const c1: u8 = @truncate(((t * 4 + py + px_pair + 2) % 15) + 1);
                p.vram[0x10000 + t * 32 + py * 4 + px_pair] = c0 | (c1 << 4);
            }
        }
    }

    // Populate 64 OAM sprites (mix of regular, flipped, semi-transparent, OBJ-window, and affine double-size)
    for (0..64) |s| {
        const sy: u16 = @truncate((s * 11 + 8) % 150);
        const sx: u16 = @truncate((s * 19 + 4) % 230);
        const affine = (s % 5) == 0;
        const dbl = (s % 10) == 0;
        const obj_mode: u16 = if (affine) (if (dbl) 3 else 1) else 0;
        const gfx_mode: u16 = if ((s % 7) == 0) 1 else if (s == 13) 2 else 0; // 1=semi-trans, 2=objwin
        const is_8bpp: u16 = if ((s & 3) == 3) (1 << 13) else 0;
        const shape: u16 = @truncate(s % 3);
        const attr0: u16 = sy | (obj_mode << 8) | (gfx_mode << 10) | is_8bpp | (shape << 14);

        const rot_or_flip: u16 = if (affine) @as(u16, @truncate(s % 16)) << 9 else (@as(u16, @truncate(s & 3)) << 12);
        const size: u16 = @truncate((s >> 1) & 3);
        const attr1: u16 = sx | rot_or_flip | (size << 14);

        const tid: u16 = @truncate((s * 2) & 0x3F);
        const prio: u16 = @truncate(s & 3);
        const palb: u16 = @truncate((s + 1) & 0x0F);
        const attr2: u16 = tid | (prio << 10) | (palb << 12);

        writeOam16(p, s * 4, attr0);
        writeOam16(p, s * 4 + 1, attr1);
        writeOam16(p, s * 4 + 2, attr2);
    }

    // Populate 16 affine OAM rotation/scale matrices
    for (0..16) |m| {
        const angle = @as(f32, @floatFromInt(m)) * 0.392699;
        const scale = 256.0 + @as(f32, @floatFromInt(m)) * 12.0;
        const c: i16 = @intFromFloat(@cos(angle) * scale);
        const s: i16 = @intFromFloat(@sin(angle) * scale);
        writeOam16(p, m * 16 + 3, @bitCast(c));
        writeOam16(p, m * 16 + 7, @bitCast(@as(i16, -s)));
        writeOam16(p, m * 16 + 11, @bitCast(s));
        writeOam16(p, m * 16 + 15, @bitCast(c));
    }
}

export fn benchmark() u64 {
    initSceneAssets(&ppu);

    var hasher = std.hash.Fnv1a_64.init();

    // Pass 1: Mode 0 (4 tiled BGs + WIN0 HUD + WIN1 spotlight + OBJ + 16-step alpha blend)
    ppu.dispcnt = 0x00 | (1 << 6) | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 11) | (1 << 12) | (1 << 13) | (1 << 14);
    ppu.bgcnt = .{
        0 | (0 << 2) | (24 << 8) | (3 << 14), // BG0: prio 0, 64x64 4bpp
        1 | (0 << 2) | (28 << 8), // BG1: prio 1, 32x32 4bpp
        2 | (1 << 2) | (28 << 8) | (1 << 7), // BG2: prio 2, 32x32 8bpp
        3 | (0 << 2) | (24 << 8), // BG3: prio 3, 32x32 4bpp
    };
    ppu.bghofs = .{ 13, 29, 47, 5 };
    ppu.bgvofs = .{ 7, 19, 31, 11 };
    ppu.win0h = (16 << 8) | 224;
    ppu.win0v = (12 << 8) | 148;
    ppu.win1h = (80 << 8) | 160;
    ppu.win1v = (40 << 8) | 120;
    ppu.winin = (0x3D << 8) | 0x3F;
    ppu.winout = (0x3F << 8) | 0x17;
    ppu.bldcnt = 0x04 | (1 << 6) | (0x0A << 8); // Alpha blend BG2 over BG1/BG3
    ppu.bldalpha = (6 << 8) | 10; // EVA=10, EVB=6
    ppu.renderFrame();
    ppu_mod.hashFramebufferSimd(&ppu.fb, &hasher);

    // Pass 2: Mode 1 (BG0/BG1 regular + BG2 affine rotation/scale + brightness fade)
    ppu.dispcnt = 0x01 | (1 << 6) | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 12) | (1 << 15);
    ppu.bgcnt[2] = 1 | (1 << 2) | (29 << 8) | (1 << 13) | (1 << 14); // 256x256 wrap affine
    ppu.bg_pa[0] = 220;
    ppu.bg_pb[0] = -96;
    ppu.bg_pc[0] = 96;
    ppu.bg_pd[0] = 220;
    ppu.bg_x[0] = 64 << 8;
    ppu.bg_y[0] = 32 << 8;
    ppu.bldcnt = 0x0F | (2 << 6); // Brightness increase (white fade)
    ppu.bldy = 5;
    ppu.renderFrame();
    ppu_mod.hashFramebufferSimd(&ppu.fb, &hasher);

    // Pass 3: Mode 2 (Dual affine BG2 + BG3 + OBJ + black fade)
    ppu.dispcnt = 0x02 | (1 << 6) | (1 << 10) | (1 << 11) | (1 << 12);
    ppu.bgcnt[3] = 2 | (1 << 2) | (30 << 8) | (1 << 14); // 256x256 clamp affine
    ppu.bg_pa[1] = 180;
    ppu.bg_pb[1] = 64;
    ppu.bg_pc[1] = -64;
    ppu.bg_pd[1] = 180;
    ppu.bg_x[1] = 16 << 8;
    ppu.bg_y[1] = 16 << 8;
    ppu.bldcnt = 0x1F | (3 << 6); // Brightness decrease (black fade)
    ppu.bldy = 4;
    ppu.renderFrame();
    ppu_mod.hashFramebufferSimd(&ppu.fb, &hasher);

    return hasher.final();
}
