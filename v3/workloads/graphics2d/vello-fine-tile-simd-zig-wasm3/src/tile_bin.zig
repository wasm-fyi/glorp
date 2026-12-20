const std = @import("std");
const flatten = @import("flatten.zig");

pub const TILE_SIZE: usize = 16;
pub const WIDTH: usize = 256;
pub const HEIGHT: usize = 256;
pub const TILES_X: usize = WIDTH / TILE_SIZE; // 16
pub const TILES_Y: usize = HEIGHT / TILE_SIZE; // 16
pub const NUM_TILES: usize = TILES_X * TILES_Y; // 256

/// Tile-local segment coordinates (`y_top < y_bot` in `[0, 16]`, `x_top`/`x_bot` relative to tile left edge).
pub const TileSegment = struct {
    x_top: f32,
    y_top: f32,
    x_bot: f32,
    y_bot: f32,
    sign: f32,
};

pub const BinEntry = struct {
    tile_idx: u16,
    seg: TileSegment,
};

pub const TileGrid = struct {
    allocator: std.mem.Allocator,
    /// Full-height integer backdrop winding prefix per tile
    backdrop: [NUM_TILES]i32 = @splat(0),
    /// Per-scanline fractional/partial-height backdrop winding prefix (16 KiB, L1-resident)
    row_backdrop: [NUM_TILES][TILE_SIZE]f32 = @splat(@splat(0.0)),
    tile_has_row_bd: [NUM_TILES]bool = @splat(false),
    tile_counts: [NUM_TILES]u32 = @splat(0),
    tile_offsets: [NUM_TILES + 1]u32 = @splat(0),
    staging: std.ArrayListUnmanaged(BinEntry) = .empty,
    binned: std.ArrayListUnmanaged(TileSegment) = .empty,

    pub fn init(allocator: std.mem.Allocator) TileGrid {
        return .{ .allocator = allocator };
    }

    pub fn clear(self: *TileGrid) void {
        @memset(&self.backdrop, 0);
        @memset(&self.row_backdrop, @splat(0.0));
        @memset(&self.tile_has_row_bd, false);
        @memset(&self.tile_counts, 0);
        self.staging.items.len = 0;
        self.binned.items.len = 0;
    }

    /// Bin all flattened path segments into 16x16 tiles and compute exact SIMD128 horizontal backdrop prefixes.
    pub fn binSegments(self: *TileGrid, segs: []const flatten.Segment) !void {
        self.clear();
        const ts_f: f32 = @floatFromInt(TILE_SIZE);
        const h_f: f32 = @floatFromInt(HEIGHT);
        const w_f: f32 = @floatFromInt(WIDTH);

        for (segs) |raw| {
            // Orient segment monotonically top-to-bottom (`ya < yb`)
            var xa = raw.x0;
            var ya = raw.y0;
            var xb = raw.x1;
            var yb = raw.y1;
            var sign: f32 = 1.0;
            var sign_i: i32 = 1;
            if (ya > yb) {
                xa = raw.x1;
                ya = raw.y1;
                xb = raw.x0;
                yb = raw.y0;
                sign = -1.0;
                sign_i = -1;
            }
            if (yb <= 0.0 or ya >= h_f or yb - ya < 1e-6) continue;

            const dx = xb - xa;
            const dy = yb - ya;
            const inv_dy = 1.0 / dy;

            const ty_start: usize = @intFromFloat(@max(0.0, @floor(ya / ts_f)));
            const ty_end_excl: usize = @min(TILES_Y, @as(usize, @intFromFloat(@ceil(@min(yb, h_f) / ts_f))));

            var ty = ty_start;
            while (ty < ty_end_excl) : (ty += 1) {
                const row_y0: f32 = @floatFromInt(ty * TILE_SIZE);
                const row_y1: f32 = row_y0 + ts_f;

                const cy0 = @max(ya, row_y0);
                const cy1 = @min(yb, row_y1);
                if (cy1 - cy0 < 1e-6) continue;

                const cx0 = xa + (cy0 - ya) * inv_dy * dx;
                const cx1 = xa + (cy1 - ya) * inv_dy * dx;
                const x_min = @min(cx0, cx1);
                const x_max = @max(cx0, cx1);

                if (x_min >= w_f) continue;

                const ly0 = cy0 - row_y0;
                const ly1 = cy1 - row_y0;

                const tx_lo_i: i32 = @intFromFloat(@floor(x_min / ts_f));
                const tx_hi_i: i32 = @intFromFloat(@floor(x_max / ts_f));

                // 1. All tiles tx >= max(0, tx_hi_i + 1) lie strictly to the RIGHT of this segment
                const tx_bd_i = @max(0, tx_hi_i + 1);
                if (tx_bd_i < @as(i32, TILES_X)) {
                    const tidx_bd = ty * TILES_X + @as(usize, @intCast(tx_bd_i));
                    if (ly0 <= 1e-5 and ly1 >= ts_f - 1e-5) {
                        // Full tile height -> fast integer backdrop delta
                        self.backdrop[tidx_bd] += sign_i;
                    } else {
                        // Partial height -> exact per-row backdrop delta
                        const r0: usize = @intFromFloat(@max(0.0, @floor(ly0)));
                        const r1: usize = @min(TILE_SIZE, @as(usize, @intFromFloat(@ceil(ly1))));
                        var r = r0;
                        while (r < r1) : (r += 1) {
                            const rf: f32 = @floatFromInt(r);
                            const ov = @min(ly1, rf + 1.0) - @max(ly0, rf);
                            if (ov > 0.0) {
                                self.row_backdrop[tidx_bd][r] += sign * ov;
                            }
                        }
                    }
                }

                // 2. Overlapping tiles tx in [max(0, tx_lo_i), min(TILES_X-1, tx_hi_i)] receive the segment
                if (tx_hi_i < 0) continue;
                const tx_lo: usize = @intCast(@max(0, tx_lo_i));
                const tx_hi: usize = @intCast(@min(@as(i32, TILES_X - 1), tx_hi_i));
                var tx = tx_lo;
                while (tx <= tx_hi) : (tx += 1) {
                    const tile_x0: f32 = @floatFromInt(tx * TILE_SIZE);
                    const tidx: u16 = @intCast(ty * TILES_X + tx);
                    try self.staging.append(self.allocator, .{
                        .tile_idx = tidx,
                        .seg = .{
                            .x_top = cx0 - tile_x0,
                            .y_top = ly0,
                            .x_bot = cx1 - tile_x0,
                            .y_bot = ly1,
                            .sign = sign,
                        },
                    });
                    self.tile_counts[tidx] += 1;
                }
            }
        }

        // 3. SIMD128 horizontal prefix sum for both integer `backdrop` and per-scanline `row_backdrop`
        const Vec4i = @Vector(4, i32);
        const Vec4f = @Vector(4, f32);
        const zero4i: Vec4i = @splat(0);
        const zero4f: Vec4f = @splat(0.0);

        for (0..TILES_Y) |ty| {
            const base = ty * TILES_X;

            // Integer backdrop prefix sum across 16 tiles (4 x Vec4i)
            var carry_i: i32 = 0;
            var chunk: usize = 0;
            while (chunk < TILES_X) : (chunk += 4) {
                const v: Vec4i = self.backdrop[base + chunk ..][0..4].*;
                const s1 = v + @shuffle(i32, zero4i, v, @Vector(4, i32){ 0, -1, -2, -3 });
                const s2 = s1 + @shuffle(i32, zero4i, s1, @Vector(4, i32){ 0, 0, -1, -2 });
                const out_v = s2 + @as(Vec4i, @splat(carry_i));
                self.backdrop[base + chunk ..][0..4].* = out_v;
                carry_i = out_v[3];
            }

            // Per-row partial backdrop prefix sum across tiles tx = 0..15 (vectorized over 4 rows at once!)
            var run0: Vec4f = zero4f;
            var run1: Vec4f = zero4f;
            var run2: Vec4f = zero4f;
            var run3: Vec4f = zero4f;
            for (0..TILES_X) |tx| {
                const tidx = base + tx;
                run0 += @as(Vec4f, self.row_backdrop[tidx][0..4].*);
                run1 += @as(Vec4f, self.row_backdrop[tidx][4..8].*);
                run2 += @as(Vec4f, self.row_backdrop[tidx][8..12].*);
                run3 += @as(Vec4f, self.row_backdrop[tidx][12..16].*);
                self.row_backdrop[tidx][0..4].* = run0;
                self.row_backdrop[tidx][4..8].* = run1;
                self.row_backdrop[tidx][8..12].* = run2;
                self.row_backdrop[tidx][12..16].* = run3;

                const mag = @reduce(.Max, @abs(run0) + @abs(run1) + @abs(run2) + @abs(run3));
                self.tile_has_row_bd[tidx] = mag > 1e-6;
            }
        }

        // 4. Counting-sort scatter into contiguous CSR tile segment bins
        var total: u32 = 0;
        for (0..NUM_TILES) |ti| {
            self.tile_offsets[ti] = total;
            total += self.tile_counts[ti];
        }
        self.tile_offsets[NUM_TILES] = total;

        try self.binned.resize(self.allocator, total);
        var cursors = self.tile_offsets;
        for (self.staging.items) |ent| {
            const dst = cursors[ent.tile_idx];
            cursors[ent.tile_idx] = dst + 1;
            self.binned.items[dst] = ent.seg;
        }
    }
};
