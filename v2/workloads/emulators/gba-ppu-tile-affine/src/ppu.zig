const std = @import("std");

pub const WIDTH: usize = 240;
pub const HEIGHT: usize = 160;
pub const VRAM_SIZE: usize = 96 * 1024;
pub const PAL_SIZE: usize = 1024;
pub const OAM_SIZE: usize = 1024;

// Layer IDs for priority/blending compositor
const LAYER_BG0: u8 = 0;
const LAYER_BG1: u8 = 1;
const LAYER_BG2: u8 = 2;
const LAYER_BG3: u8 = 3;
const LAYER_OBJ: u8 = 4;
const LAYER_BD: u8 = 5;

const ObjPixel = struct {
    color: u16,
    prio: u8,
    semi_trans: bool,
    obj_win: bool,
    valid: bool,
};

pub const GbaPpu = struct {
    vram: [VRAM_SIZE]u8 = @splat(0),
    pal: [PAL_SIZE]u8 = @splat(0),
    oam: [OAM_SIZE]u8 = @splat(0),
    fb: [WIDTH * HEIGHT]u16 = @splat(0),

    // Display control registers
    dispcnt: u16 = 0,
    bgcnt: [4]u16 = @splat(0),
    bghofs: [4]u16 = @splat(0),
    bgvofs: [4]u16 = @splat(0),

    // Affine BG2/BG3 parameters (8.8 signed fixed point for PA..PD, 28-bit signed for X/Y)
    bg_pa: [2]i16 = .{ 256, 256 },
    bg_pb: [2]i16 = .{ 0, 0 },
    bg_pc: [2]i16 = .{ 0, 0 },
    bg_pd: [2]i16 = .{ 256, 256 },
    bg_x: [2]i32 = .{ 0, 0 },
    bg_y: [2]i32 = .{ 0, 0 },
    int_x: [2]i32 = .{ 0, 0 },
    int_y: [2]i32 = .{ 0, 0 },

    // Window registers
    win0h: u16 = 0,
    win1h: u16 = 0,
    win0v: u16 = 0,
    win1v: u16 = 0,
    winin: u16 = 0x3F3F,
    winout: u16 = 0x3F3F,

    // Mosaic & color special effects
    mosaic: u16 = 0,
    bldcnt: u16 = 0,
    bldalpha: u16 = 0,
    bldy: u16 = 0,

    // Per-scanline working buffers
    bg_line: [4][WIDTH]u16 = @splat(@splat(0)),
    bg_opaque: [4][WIDTH]bool = @splat(@splat(false)),
    obj_line: [WIDTH]ObjPixel = undefined,
    win_mask: [WIDTH]u8 = @splat(0x3F),
    top_col: [WIDTH]u16 = @splat(0),
    bot_col: [WIDTH]u16 = @splat(0),
    top_layer: [WIDTH]u8 = @splat(LAYER_BD),
    bot_layer: [WIDTH]u8 = @splat(LAYER_BD),
    semi_obj_hit: [WIDTH]bool = @splat(false),

    pub fn reset(self: *GbaPpu) void {
        @memset(&self.vram, 0);
        @memset(&self.pal, 0);
        @memset(&self.oam, 0);
        @memset(&self.fb, 0);
        self.dispcnt = 0;
        self.bgcnt = @splat(0);
        self.bghofs = @splat(0);
        self.bgvofs = @splat(0);
        self.bg_pa = .{ 256, 256 };
        self.bg_pb = .{ 0, 0 };
        self.bg_pc = .{ 0, 0 };
        self.bg_pd = .{ 256, 256 };
        self.bg_x = .{ 0, 0 };
        self.bg_y = .{ 0, 0 };
        self.int_x = .{ 0, 0 };
        self.int_y = .{ 0, 0 };
        self.winin = 0x3F3F;
        self.winout = 0x3F3F;
        self.bldcnt = 0;
        self.bldalpha = 0;
        self.bldy = 0;
    }

    inline fn readPal16(self: *const GbaPpu, idx: usize) u16 {
        const off = (idx & 0x1FF) * 2;
        return @as(u16, self.pal[off]) | (@as(u16, self.pal[off + 1]) << 8);
    }

    inline fn readVram16(self: *const GbaPpu, byte_off: usize) u16 {
        const off = byte_off & 0x1FFFF;
        if (off + 1 >= VRAM_SIZE) return 0;
        return @as(u16, self.vram[off]) | (@as(u16, self.vram[off + 1]) << 8);
    }

    inline fn readOam16(self: *const GbaPpu, idx: usize) u16 {
        const off = (idx * 2) & (OAM_SIZE - 2);
        return @as(u16, self.oam[off]) | (@as(u16, self.oam[off + 1]) << 8);
    }

    inline fn inWindowRange(coord: usize, reg: u16) bool {
        const lo: usize = reg & 0xFF;
        const hi: usize = (reg >> 8) & 0xFF;
        if (lo <= hi) {
            return coord >= lo and coord < hi;
        }
        return coord >= lo or coord < hi;
    }

    fn computeWindowMask(self: *GbaPpu, y: usize) void {
        const win0_en = (self.dispcnt & (1 << 13)) != 0;
        const win1_en = (self.dispcnt & (1 << 14)) != 0;
        const objwin_en = (self.dispcnt & (1 << 15)) != 0;

        if (!win0_en and !win1_en and !objwin_en) {
            @memset(&self.win_mask, 0x3F);
            return;
        }

        const win0_y = win0_en and inWindowRange(y, self.win0v);
        const win1_y = win1_en and inWindowRange(y, self.win1v);
        const win0_flags: u8 = @truncate(self.winin & 0x3F);
        const win1_flags: u8 = @truncate((self.winin >> 8) & 0x3F);
        const objwin_flags: u8 = @truncate((self.winout >> 8) & 0x3F);
        const out_flags: u8 = @truncate(self.winout & 0x3F);

        for (0..WIDTH) |x| {
            // Priority: WIN0 > WIN1 > OBJWIN > WINOUT
            const x_hi = x;
            // GBA WIN0H/1H packs [X1:8..15][X2:0..7] -> swap lo/hi for X
            const w0_x1: usize = (self.win0h >> 8) & 0xFF;
            const w0_x2: usize = self.win0h & 0xFF;
            const in_w0_x = if (w0_x1 <= w0_x2) (x_hi >= w0_x1 and x_hi < w0_x2) else (x_hi >= w0_x1 or x_hi < w0_x2);

            const w1_x1: usize = (self.win1h >> 8) & 0xFF;
            const w1_x2: usize = self.win1h & 0xFF;
            const in_w1_x = if (w1_x1 <= w1_x2) (x_hi >= w1_x1 and x_hi < w1_x2) else (x_hi >= w1_x1 or x_hi < w1_x2);

            if (win0_y and in_w0_x) {
                self.win_mask[x] = win0_flags;
            } else if (win1_y and in_w1_x) {
                self.win_mask[x] = win1_flags;
            } else if (objwin_en and self.obj_line[x].obj_win) {
                self.win_mask[x] = objwin_flags;
            } else {
                self.win_mask[x] = out_flags;
            }
        }
    }

    fn renderTextBg(self: *GbaPpu, bg: usize, y: usize) void {
        const cnt = self.bgcnt[bg];
        const char_base: usize = @as(usize, (cnt >> 2) & 0x03) * 0x4000;
        const map_base: usize = @as(usize, (cnt >> 8) & 0x1F) * 0x800;
        const is_8bpp = (cnt & (1 << 7)) != 0;
        const size_code: usize = (cnt >> 14) & 0x03;
        const map_w_px: usize = if ((size_code & 1) != 0) 512 else 256;
        const map_h_px: usize = if ((size_code & 2) != 0) 512 else 256;

        const hofs: usize = self.bghofs[bg] & 0x1FF;
        const vofs: usize = self.bgvofs[bg] & 0x1FF;
        const sy = (y + vofs) & (map_h_px - 1);
        const tile_y = sy >> 3;
        const fine_y = sy & 7;

        for (0..WIDTH) |x| {
            const sx = (x + hofs) & (map_w_px - 1);
            const tile_x = sx >> 3;
            const fine_x = sx & 7;

            var block_off: usize = 0;
            if (tile_x >= 32) block_off += 0x800;
            if (tile_y >= 32) block_off += if (map_w_px == 512) 0x1000 else 0x800;

            const se_addr = map_base + block_off + ((tile_y & 31) * 32 + (tile_x & 31)) * 2;
            const entry = self.readVram16(se_addr);
            const tile_id: usize = entry & 0x3FF;
            const hflip = (entry & (1 << 10)) != 0;
            const vflip = (entry & (1 << 11)) != 0;
            const pal_bank: usize = (entry >> 12) & 0x0F;

            const px = if (hflip) (7 - fine_x) else fine_x;
            const py = if (vflip) (7 - fine_y) else fine_y;

            if (is_8bpp) {
                const addr = char_base + tile_id * 64 + py * 8 + px;
                const cidx = if (addr < VRAM_SIZE) self.vram[addr] else 0;
                if (cidx == 0) {
                    self.bg_opaque[bg][x] = false;
                } else {
                    self.bg_opaque[bg][x] = true;
                    self.bg_line[bg][x] = self.readPal16(cidx);
                }
            } else {
                const addr = char_base + tile_id * 32 + py * 4 + (px >> 1);
                const byte = if (addr < VRAM_SIZE) self.vram[addr] else 0;
                const nibble = if ((px & 1) == 0) (byte & 0x0F) else (byte >> 4);
                if (nibble == 0) {
                    self.bg_opaque[bg][x] = false;
                } else {
                    self.bg_opaque[bg][x] = true;
                    self.bg_line[bg][x] = self.readPal16(pal_bank * 16 + nibble);
                }
            }
        }
    }

    fn renderAffineBg(self: *GbaPpu, bg: usize) void {
        const aff_idx = bg - 2;
        const cnt = self.bgcnt[bg];
        const char_base: usize = @as(usize, (cnt >> 2) & 0x03) * 0x4000;
        const map_base: usize = @as(usize, (cnt >> 8) & 0x1F) * 0x800;
        const wrap = (cnt & (1 << 13)) != 0;
        const size_code: usize = (cnt >> 14) & 0x03;
        const dim: i32 = @as(i32, 128) << @intCast(size_code); // 128, 256, 512, 1024
        const tiles_per_row: usize = @intCast(dim >> 3);

        var rx = self.int_x[aff_idx];
        var ry = self.int_y[aff_idx];
        const pa: i32 = self.bg_pa[aff_idx];
        const pc: i32 = self.bg_pc[aff_idx];

        for (0..WIDTH) |x| {
            var tx = rx >> 8;
            var ty = ry >> 8;
            rx +%= pa;
            ry +%= pc;

            if (wrap) {
                tx = @mod(tx, dim);
                ty = @mod(ty, dim);
            } else if (tx < 0 or tx >= dim or ty < 0 or ty >= dim) {
                self.bg_opaque[bg][x] = false;
                continue;
            }

            const ux: usize = @intCast(tx);
            const uy: usize = @intCast(ty);
            const map_addr = map_base + (uy >> 3) * tiles_per_row + (ux >> 3);
            const tile_id: usize = if (map_addr < VRAM_SIZE) self.vram[map_addr] else 0;
            const pix_addr = char_base + tile_id * 64 + (uy & 7) * 8 + (ux & 7);
            const cidx = if (pix_addr < VRAM_SIZE) self.vram[pix_addr] else 0;
            if (cidx == 0) {
                self.bg_opaque[bg][x] = false;
            } else {
                self.bg_opaque[bg][x] = true;
                self.bg_line[bg][x] = self.readPal16(cidx);
            }
        }

        // Advance affine internal reference point by (PB, PD) for next scanline
        self.int_x[aff_idx] +%= @as(i32, self.bg_pb[aff_idx]);
        self.int_y[aff_idx] +%= @as(i32, self.bg_pd[aff_idx]);
    }

    fn renderSprites(self: *GbaPpu, y: usize) void {
        for (0..WIDTH) |x| {
            self.obj_line[x] = .{
                .color = 0,
                .prio = 4,
                .semi_trans = false,
                .obj_win = false,
                .valid = false,
            };
        }
        if ((self.dispcnt & (1 << 12)) == 0) return;

        const one_dim_mapping = (self.dispcnt & (1 << 6)) != 0;
        const size_table = [4][4][2]u8{
            .{ .{ 8, 8 }, .{ 16, 16 }, .{ 32, 32 }, .{ 64, 64 } }, // Square
            .{ .{ 16, 8 }, .{ 32, 8 }, .{ 32, 16 }, .{ 64, 32 } }, // Horizontal
            .{ .{ 8, 16 }, .{ 8, 32 }, .{ 16, 32 }, .{ 32, 64 } }, // Vertical
            .{ .{ 8, 8 }, .{ 8, 8 }, .{ 8, 8 }, .{ 8, 8 } },
        };

        var idx: usize = 0;
        while (idx < 128) : (idx += 1) {
            const attr0 = self.readOam16(idx * 4);
            const attr1 = self.readOam16(idx * 4 + 1);
            const attr2 = self.readOam16(idx * 4 + 2);

            const obj_mode = (attr0 >> 8) & 0x03;
            if (obj_mode == 2) continue; // Disabled

            const shape = (attr0 >> 14) & 0x03;
            const size = (attr1 >> 14) & 0x03;
            const spr_w: i32 = size_table[shape][size][0];
            const spr_h: i32 = size_table[shape][size][1];
            const is_affine = (obj_mode == 1 or obj_mode == 3);
            const bound_w = if (obj_mode == 3) spr_w * 2 else spr_w;
            const bound_h = if (obj_mode == 3) spr_h * 2 else spr_h;

            var spr_y: i32 = @intCast(attr0 & 0xFF);
            if (spr_y >= 160) spr_y -= 256;
            const iy: i32 = @intCast(y);
            if (iy < spr_y or iy >= spr_y + bound_h) continue;

            var spr_x: i32 = @intCast(attr1 & 0x1FF);
            if (spr_x >= 240) spr_x -= 512;

            const gfx_mode = (attr0 >> 10) & 0x03;
            const is_8bpp = (attr0 & (1 << 13)) != 0;
            const prio: u8 = @truncate((attr2 >> 10) & 0x03);
            const pal_bank: usize = (attr2 >> 12) & 0x0F;
            const tile_base: usize = attr2 & 0x3FF;
            const obj_vram_base: usize = 0x10000;

            var pa: i32 = 256;
            var pb: i32 = 0;
            var pc: i32 = 0;
            var pd: i32 = 256;
            if (is_affine) {
                const mat_idx: usize = (attr1 >> 9) & 0x1F;
                pa = @as(i16, @bitCast(self.readOam16(mat_idx * 16 + 3)));
                pb = @as(i16, @bitCast(self.readOam16(mat_idx * 16 + 7)));
                pc = @as(i16, @bitCast(self.readOam16(mat_idx * 16 + 11)));
                pd = @as(i16, @bitCast(self.readOam16(mat_idx * 16 + 15)));
            }

            const local_y = iy - spr_y;
            const hflip = (!is_affine) and ((attr1 & (1 << 12)) != 0);
            const vflip = (!is_affine) and ((attr1 & (1 << 13)) != 0);

            var dx: i32 = 0;
            while (dx < bound_w) : (dx += 1) {
                const screen_x = spr_x + dx;
                if (screen_x < 0 or screen_x >= @as(i32, WIDTH)) continue;
                const ux_screen: usize = @intCast(screen_x);

                var tex_x: i32 = undefined;
                var tex_y: i32 = undefined;
                if (is_affine) {
                    const cx = dx - (bound_w >> 1);
                    const cy = local_y - (bound_h >> 1);
                    tex_x = ((pa * cx + pb * cy) >> 8) + (spr_w >> 1);
                    tex_y = ((pc * cx + pd * cy) >> 8) + (spr_h >> 1);
                    if (tex_x < 0 or tex_x >= spr_w or tex_y < 0 or tex_y >= spr_h) continue;
                } else {
                    tex_x = if (hflip) (spr_w - 1 - dx) else dx;
                    tex_y = if (vflip) (spr_h - 1 - local_y) else local_y;
                }

                const tx: usize = @intCast(tex_x >> 3);
                const ty: usize = @intCast(tex_y >> 3);
                const fx: usize = @intCast(tex_x & 7);
                const fy: usize = @intCast(tex_y & 7);
                const tiles_row: usize = @intCast(spr_w >> 3);

                const tile_step: usize = if (is_8bpp) 2 else 1;
                const tile_id = if (one_dim_mapping)
                    tile_base + (ty * tiles_row + tx) * tile_step
                else
                    (tile_base & ~@as(usize, 0x1F)) + ty * 32 + ((tile_base & 0x1F) + tx * tile_step);

                var color: u16 = 0;
                var opaque_px = false;
                if (is_8bpp) {
                    const addr = obj_vram_base + (tile_id & 0x3FF) * 32 + fy * 8 + fx;
                    const cidx = if (addr < VRAM_SIZE) self.vram[addr] else 0;
                    if (cidx != 0) {
                        opaque_px = true;
                        color = self.readPal16(256 + @as(usize, cidx));
                    }
                } else {
                    const addr = obj_vram_base + (tile_id & 0x3FF) * 32 + fy * 4 + (fx >> 1);
                    const byte = if (addr < VRAM_SIZE) self.vram[addr] else 0;
                    const nibble = if ((fx & 1) == 0) (byte & 0x0F) else (byte >> 4);
                    if (nibble != 0) {
                        opaque_px = true;
                        color = self.readPal16(256 + pal_bank * 16 + nibble);
                    }
                }

                if (!opaque_px) continue;

                if (gfx_mode == 2) {
                    self.obj_line[ux_screen].obj_win = true;
                    continue;
                }

                if (!self.obj_line[ux_screen].valid or prio < self.obj_line[ux_screen].prio) {
                    self.obj_line[ux_screen].color = color;
                    self.obj_line[ux_screen].prio = prio;
                    self.obj_line[ux_screen].semi_trans = (gfx_mode == 1);
                    self.obj_line[ux_screen].valid = true;
                }
            }
        }
    }

    pub fn renderScanline(self: *GbaPpu, y: usize) void {
        const mode = self.dispcnt & 0x07;
        for (0..4) |bg| {
            @memset(&self.bg_opaque[bg], false);
        }

        if (mode == 0) {
            for (0..4) |bg| {
                if ((self.dispcnt & (@as(u16, 1) << @intCast(8 + bg))) != 0) {
                    self.renderTextBg(bg, y);
                }
            }
        } else if (mode == 1) {
            if ((self.dispcnt & (1 << 8)) != 0) self.renderTextBg(0, y);
            if ((self.dispcnt & (1 << 9)) != 0) self.renderTextBg(1, y);
            if ((self.dispcnt & (1 << 10)) != 0) self.renderAffineBg(2);
        } else if (mode == 2) {
            if ((self.dispcnt & (1 << 10)) != 0) self.renderAffineBg(2);
            if ((self.dispcnt & (1 << 11)) != 0) self.renderAffineBg(3);
        }

        self.renderSprites(y);
        self.computeWindowMask(y);

        const backdrop = self.readPal16(0);

        // Priority compositor: pick top-most and second-most visible layers per pixel
        for (0..WIDTH) |x| {
            const wmask = self.win_mask[x];
            var top_c: u16 = backdrop;
            var bot_c: u16 = backdrop;
            var top_l: u8 = LAYER_BD;
            var bot_l: u8 = LAYER_BD;
            var top_p: u8 = 4;
            var bot_p: u8 = 4;

            for (0..4) |bg| {
                if ((wmask & (@as(u8, 1) << @intCast(bg))) == 0) continue;
                if (!self.bg_opaque[bg][x]) continue;
                const p: u8 = @truncate(self.bgcnt[bg] & 0x03);
                const c = self.bg_line[bg][x];
                if (p < top_p or (p == top_p and @as(u8, @intCast(bg)) < top_l)) {
                    bot_c = top_c;
                    bot_l = top_l;
                    bot_p = top_p;
                    top_c = c;
                    top_l = @intCast(bg);
                    top_p = p;
                } else if (p < bot_p or (p == bot_p and @as(u8, @intCast(bg)) < bot_l)) {
                    bot_c = c;
                    bot_l = @intCast(bg);
                    bot_p = p;
                }
            }

            if ((wmask & (1 << 4)) != 0 and self.obj_line[x].valid) {
                const op = self.obj_line[x].prio;
                const oc = self.obj_line[x].color;
                // OBJ beats BG of equal or higher priority number
                if (op <= top_p) {
                    bot_c = top_c;
                    bot_l = top_l;
                    bot_p = top_p;
                    top_c = oc;
                    top_l = LAYER_OBJ;
                    top_p = op;
                } else if (op <= bot_p) {
                    bot_c = oc;
                    bot_l = LAYER_OBJ;
                    bot_p = op;
                }
            }

            self.top_col[x] = top_c;
            self.bot_col[x] = bot_c;
            self.top_layer[x] = top_l;
            self.bot_layer[x] = bot_l;
            self.semi_obj_hit[x] = (top_l == LAYER_OBJ and self.obj_line[x].semi_trans);
        }

        // Apply 16-step alpha blending or brightness fade in 8-pixel SIMD batches
        const bld_mode = (self.bldcnt >> 6) & 0x03;
        const target1_mask: u8 = @truncate(self.bldcnt & 0x3F);
        const target2_mask: u8 = @truncate((self.bldcnt >> 8) & 0x3F);
        const eva: u16 = @min(@as(u16, 16), self.bldalpha & 0x1F);
        const evb: u16 = @min(@as(u16, 16), (self.bldalpha >> 8) & 0x1F);
        const evy: u16 = @min(@as(u16, 16), self.bldy & 0x1F);

        const row_off = y * WIDTH;
        const mask5: @Vector(8, u16) = @splat(0x1F);
        const max31: @Vector(8, u16) = @splat(31);
        const eva_v: @Vector(8, u16) = @splat(eva);
        const evb_v: @Vector(8, u16) = @splat(evb);
        const evy_v: @Vector(8, u16) = @splat(evy);

        var x: usize = 0;
        while (x < WIDTH) : (x += 8) {
            const tv: @Vector(8, u16) = self.top_col[x..][0..8].*;
            const bv: @Vector(8, u16) = self.bot_col[x..][0..8].*;

            // Compute alpha-blended candidate in SIMD across 8 BGR555 pixels
            const tr = tv & mask5;
            const tg = (tv >> @splat(5)) & mask5;
            const tb = (tv >> @splat(10)) & mask5;

            const br = bv & mask5;
            const bg_c = (bv >> @splat(5)) & mask5;
            const bb = (bv >> @splat(10)) & mask5;

            const ar: @Vector(8, u16) = @min(max31, ((tr *% eva_v) +% (br *% evb_v)) >> @splat(4));
            const ag: @Vector(8, u16) = @min(max31, ((tg *% eva_v) +% (bg_c *% evb_v)) >> @splat(4));
            const ab: @Vector(8, u16) = @min(max31, ((tb *% eva_v) +% (bb *% evb_v)) >> @splat(4));
            const alpha_vec = ar | (ag << @splat(5)) | (ab << @splat(10));

            // Brightness increase (white fade) and decrease (black fade) in SIMD
            const wr = tr + (((max31 - tr) *% evy_v) >> @splat(4));
            const wg = tg + (((max31 - tg) *% evy_v) >> @splat(4));
            const wb = tb + (((max31 - tb) *% evy_v) >> @splat(4));
            const white_vec = wr | (wg << @splat(5)) | (wb << @splat(10));

            const dr = tr - ((tr *% evy_v) >> @splat(4));
            const dg = tg - ((tg *% evy_v) >> @splat(4));
            const db = tb - ((tb *% evy_v) >> @splat(4));
            const black_vec = dr | (dg << @splat(5)) | (db << @splat(10));

            var out_arr: [8]u16 = tv;
            const alpha_arr: [8]u16 = alpha_vec;
            const white_arr: [8]u16 = white_vec;
            const black_arr: [8]u16 = black_vec;

            inline for (0..8) |lane| {
                const px = x + lane;
                const sfx_en = (self.win_mask[px] & (1 << 5)) != 0;
                const t1 = (target1_mask & (@as(u8, 1) << @intCast(self.top_layer[px]))) != 0;
                const t2 = (target2_mask & (@as(u8, 1) << @intCast(self.bot_layer[px]))) != 0;

                if (self.semi_obj_hit[px] and t2) {
                    out_arr[lane] = alpha_arr[lane];
                } else if (sfx_en and t1) {
                    if (bld_mode == 1 and t2) {
                        out_arr[lane] = alpha_arr[lane];
                    } else if (bld_mode == 2) {
                        out_arr[lane] = white_arr[lane];
                    } else if (bld_mode == 3) {
                        out_arr[lane] = black_arr[lane];
                    }
                }
            }

            self.fb[row_off + x ..][0..8].* = out_arr;
        }
    }

    pub fn renderFrame(self: *GbaPpu) void {
        self.int_x = self.bg_x;
        self.int_y = self.bg_y;
        for (0..HEIGHT) |y| {
            self.renderScanline(y);
        }
    }
};

/// SIMD BGR555 framebuffer checksum & luminance accumulator.
pub fn hashFramebufferSimd(fb: []const u16, hasher: *std.hash.Fnv1a_64) void {
    hasher.update(std.mem.sliceAsBytes(fb));
    var acc: @Vector(4, u32) = @splat(0);
    var i: usize = 0;
    while (i + 4 <= fb.len) : (i += 4) {
        const v = @Vector(4, u32){
            fb[i],
            fb[i + 1],
            fb[i + 2],
            fb[i + 3],
        };
        const r = v & @as(@Vector(4, u32), @splat(0x1F));
        const g = (v >> @splat(5)) & @as(@Vector(4, u32), @splat(0x1F));
        const b = (v >> @splat(10)) & @as(@Vector(4, u32), @splat(0x1F));
        const luma = (r *% @as(@Vector(4, u32), @splat(77))) +%
            (g *% @as(@Vector(4, u32), @splat(150))) +%
            (b *% @as(@Vector(4, u32), @splat(29)));
        acc +%= luma;
    }
    const total_luma: u64 = @reduce(.Add, acc);
    hasher.update(std.mem.asBytes(&total_luma));
}
