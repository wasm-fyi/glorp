const std = @import("std");

pub const TABLE_DIM: usize = 33;
pub const TABLE_LEN: usize = TABLE_DIM * TABLE_DIM * TABLE_DIM;
pub const MAX_COLORS: usize = 256;

const Axis = enum(u2) {
    red = 0,
    green = 1,
    blue = 2,
};

pub const Box = struct {
    r0: usize,
    r1: usize,
    g0: usize,
    g1: usize,
    b0: usize,
    b1: usize,
    vol: i64,
};

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,
};

pub const QuantResult = struct {
    palette_len: usize,
    total_sq_err: u64,
    digest: u64,
};

pub const WuQuantizer = struct {
    wt: [TABLE_LEN]i64,
    mr: [TABLE_LEN]i64,
    mg: [TABLE_LEN]i64,
    mb: [TABLE_LEN]i64,
    m2: [TABLE_LEN]i64,
    tag: [TABLE_LEN]u8,
    cubes: [MAX_COLORS]Box,
    vv: [MAX_COLORS]f64,
    palette: [MAX_COLORS]Rgb,

    inline fn idx(r: usize, g: usize, b: usize) usize {
        return (r * TABLE_DIM + g) * TABLE_DIM + b;
    }

    pub fn clear(self: *WuQuantizer) void {
        @memset(&self.wt, 0);
        @memset(&self.mr, 0);
        @memset(&self.mg, 0);
        @memset(&self.mb, 0);
        @memset(&self.m2, 0);
        @memset(&self.tag, 0);
    }

    fn hist3d(self: *WuQuantizer, pixels: []const Rgb) void {
        self.clear();
        for (pixels) |px| {
            const ir: usize = (@as(usize, px.r) >> 3) + 1;
            const ig: usize = (@as(usize, px.g) >> 3) + 1;
            const ib: usize = (@as(usize, px.b) >> 3) + 1;
            const i = idx(ir, ig, ib);
            const r: i64 = px.r;
            const g: i64 = px.g;
            const b: i64 = px.b;
            self.wt[i] += 1;
            self.mr[i] += r;
            self.mg[i] += g;
            self.mb[i] += b;
            self.m2[i] += r * r + g * g + b * b;
        }
    }

    fn m3d(self: *WuQuantizer) void {
        var area_wt: [TABLE_DIM]i64 = undefined;
        var area_r: [TABLE_DIM]i64 = undefined;
        var area_g: [TABLE_DIM]i64 = undefined;
        var area_b: [TABLE_DIM]i64 = undefined;
        var area_2: [TABLE_DIM]i64 = undefined;

        for (1..TABLE_DIM) |r| {
            @memset(&area_wt, 0);
            @memset(&area_r, 0);
            @memset(&area_g, 0);
            @memset(&area_b, 0);
            @memset(&area_2, 0);

            for (1..TABLE_DIM) |g| {
                var line_wt: i64 = 0;
                var line_r: i64 = 0;
                var line_g: i64 = 0;
                var line_b: i64 = 0;
                var line_2: i64 = 0;

                for (1..TABLE_DIM) |b| {
                    const cur = idx(r, g, b);
                    const prev_r = idx(r - 1, g, b);

                    line_wt += self.wt[cur];
                    line_r += self.mr[cur];
                    line_g += self.mg[cur];
                    line_b += self.mb[cur];
                    line_2 += self.m2[cur];

                    area_wt[b] += line_wt;
                    area_r[b] += line_r;
                    area_g[b] += line_g;
                    area_b[b] += line_b;
                    area_2[b] += line_2;

                    self.wt[cur] = self.wt[prev_r] + area_wt[b];
                    self.mr[cur] = self.mr[prev_r] + area_r[b];
                    self.mg[cur] = self.mg[prev_r] + area_g[b];
                    self.mb[cur] = self.mb[prev_r] + area_b[b];
                    self.m2[cur] = self.m2[prev_r] + area_2[b];
                }
            }
        }
    }

    fn vol(cube: *const Box, mmt: *const [TABLE_LEN]i64) i64 {
        return mmt[idx(cube.r1, cube.g1, cube.b1)] -
            mmt[idx(cube.r1, cube.g1, cube.b0)] -
            mmt[idx(cube.r1, cube.g0, cube.b1)] +
            mmt[idx(cube.r1, cube.g0, cube.b0)] -
            mmt[idx(cube.r0, cube.g1, cube.b1)] +
            mmt[idx(cube.r0, cube.g1, cube.b0)] +
            mmt[idx(cube.r0, cube.g0, cube.b1)] -
            mmt[idx(cube.r0, cube.g0, cube.b0)];
    }

    fn bottom(cube: *const Box, dir: Axis, mmt: *const [TABLE_LEN]i64) i64 {
        return switch (dir) {
            .red => -mmt[idx(cube.r0, cube.g1, cube.b1)] +
                mmt[idx(cube.r0, cube.g1, cube.b0)] +
                mmt[idx(cube.r0, cube.g0, cube.b1)] -
                mmt[idx(cube.r0, cube.g0, cube.b0)],
            .green => -mmt[idx(cube.r1, cube.g0, cube.b1)] +
                mmt[idx(cube.r1, cube.g0, cube.b0)] +
                mmt[idx(cube.r0, cube.g0, cube.b1)] -
                mmt[idx(cube.r0, cube.g0, cube.b0)],
            .blue => -mmt[idx(cube.r1, cube.g1, cube.b0)] +
                mmt[idx(cube.r1, cube.g0, cube.b0)] +
                mmt[idx(cube.r0, cube.g1, cube.b0)] -
                mmt[idx(cube.r0, cube.g0, cube.b0)],
        };
    }

    fn top(cube: *const Box, dir: Axis, pos: usize, mmt: *const [TABLE_LEN]i64) i64 {
        return switch (dir) {
            .red => mmt[idx(pos, cube.g1, cube.b1)] -
                mmt[idx(pos, cube.g1, cube.b0)] -
                mmt[idx(pos, cube.g0, cube.b1)] +
                mmt[idx(pos, cube.g0, cube.b0)],
            .green => mmt[idx(cube.r1, pos, cube.b1)] -
                mmt[idx(cube.r1, pos, cube.b0)] -
                mmt[idx(cube.r0, pos, cube.b1)] +
                mmt[idx(cube.r0, pos, cube.b0)],
            .blue => mmt[idx(cube.r1, cube.g1, pos)] -
                mmt[idx(cube.r1, cube.g0, pos)] -
                mmt[idx(cube.r0, cube.g1, pos)] +
                mmt[idx(cube.r0, cube.g0, pos)],
        };
    }

    fn variance(self: *const WuQuantizer, cube: *const Box) f64 {
        const dr = @as(f64, @floatFromInt(vol(cube, &self.mr)));
        const dg = @as(f64, @floatFromInt(vol(cube, &self.mg)));
        const db = @as(f64, @floatFromInt(vol(cube, &self.mb)));
        const xx = @as(f64, @floatFromInt(vol(cube, &self.m2)));
        const w = @as(f64, @floatFromInt(vol(cube, &self.wt)));
        if (w <= 0.0) return 0.0;
        return xx - (dr * dr + dg * dg + db * db) / w;
    }

    fn maximize(
        self: *const WuQuantizer,
        cube: *const Box,
        dir: Axis,
        first: usize,
        last: usize,
        cut_pos: *usize,
        whole_r: i64,
        whole_g: i64,
        whole_b: i64,
        whole_w: i64,
    ) f64 {
        const base_r = bottom(cube, dir, &self.mr);
        const base_g = bottom(cube, dir, &self.mg);
        const base_b = bottom(cube, dir, &self.mb);
        const base_w = bottom(cube, dir, &self.wt);

        var max_val: f64 = 0.0;
        cut_pos.* = 0;

        for (first..last) |i| {
            var half_r = base_r + top(cube, dir, i, &self.mr);
            var half_g = base_g + top(cube, dir, i, &self.mg);
            var half_b = base_b + top(cube, dir, i, &self.mb);
            var half_w = base_w + top(cube, dir, i, &self.wt);
            if (half_w == 0) continue;

            var temp = @as(f64, @floatFromInt(half_r * half_r + half_g * half_g + half_b * half_b)) /
                @as(f64, @floatFromInt(half_w));

            half_r = whole_r - half_r;
            half_g = whole_g - half_g;
            half_b = whole_b - half_b;
            half_w = whole_w - half_w;
            if (half_w == 0) continue;

            temp += @as(f64, @floatFromInt(half_r * half_r + half_g * half_g + half_b * half_b)) /
                @as(f64, @floatFromInt(half_w));

            if (temp > max_val) {
                max_val = temp;
                cut_pos.* = i;
            }
        }
        return max_val;
    }

    fn cut(self: *WuQuantizer, set1: *Box, set2: *Box) bool {
        const whole_r = vol(set1, &self.mr);
        const whole_g = vol(set1, &self.mg);
        const whole_b = vol(set1, &self.mb);
        const whole_w = vol(set1, &self.wt);

        var cutr: usize = 0;
        var cutg: usize = 0;
        var cutb: usize = 0;

        const maxr = self.maximize(set1, .red, set1.r0 + 1, set1.r1, &cutr, whole_r, whole_g, whole_b, whole_w);
        const maxg = self.maximize(set1, .green, set1.g0 + 1, set1.g1, &cutg, whole_r, whole_g, whole_b, whole_w);
        const maxb = self.maximize(set1, .blue, set1.b0 + 1, set1.b1, &cutb, whole_r, whole_g, whole_b, whole_w);

        const dir: Axis = if (maxr >= maxg and maxr >= maxb) blk: {
            if (cutr == 0) return false;
            break :blk .red;
        } else if (maxg >= maxr and maxg >= maxb) .green else .blue;

        set2.r1 = set1.r1;
        set2.g1 = set1.g1;
        set2.b1 = set1.b1;

        switch (dir) {
            .red => {
                set2.r0 = cutr;
                set1.r1 = cutr;
                set2.g0 = set1.g0;
                set2.b0 = set1.b0;
            },
            .green => {
                set2.g0 = cutg;
                set1.g1 = cutg;
                set2.r0 = set1.r0;
                set2.b0 = set1.b0;
            },
            .blue => {
                set2.b0 = cutb;
                set1.b1 = cutb;
                set2.r0 = set1.r0;
                set2.g0 = set1.g0;
            },
        }

        set1.vol = @as(i64, @intCast((set1.r1 - set1.r0) * (set1.g1 - set1.g0) * (set1.b1 - set1.b0)));
        set2.vol = @as(i64, @intCast((set2.r1 - set2.r0) * (set2.g1 - set2.g0) * (set2.b1 - set2.b0)));
        return true;
    }

    fn mark(self: *WuQuantizer, cube: *const Box, label: u8) void {
        for (cube.r0 + 1..cube.r1 + 1) |r| {
            for (cube.g0 + 1..cube.g1 + 1) |g| {
                for (cube.b0 + 1..cube.b1 + 1) |b| {
                    self.tag[idx(r, g, b)] = label;
                }
            }
        }
    }

    pub fn quantize(self: *WuQuantizer, pixels: []const Rgb, max_colors: usize, out_indices: []u8) QuantResult {
        self.hist3d(pixels);
        self.m3d();

        self.cubes[0] = .{
            .r0 = 0,
            .r1 = 32,
            .g0 = 0,
            .g1 = 32,
            .b0 = 0,
            .b1 = 32,
            .vol = 32 * 32 * 32,
        };
        @memset(&self.vv, 0.0);

        var next: usize = 0;
        var k: usize = max_colors;
        var i: usize = 1;
        while (i < k) : (i += 1) {
            if (self.cut(&self.cubes[next], &self.cubes[i])) {
                self.vv[next] = if (self.cubes[next].vol > 1) self.variance(&self.cubes[next]) else 0.0;
                self.vv[i] = if (self.cubes[i].vol > 1) self.variance(&self.cubes[i]) else 0.0;
            } else {
                self.vv[next] = 0.0;
                i -= 1;
            }
            next = 0;
            var temp = self.vv[0];
            for (1..i + 1) |j| {
                if (self.vv[j] > temp) {
                    temp = self.vv[j];
                    next = j;
                }
            }
            if (temp <= 0.0) {
                k = i + 1;
                break;
            }
        }

        for (0..k) |c| {
            self.mark(&self.cubes[c], @intCast(c));
            const weight = vol(&self.cubes[c], &self.wt);
            if (weight > 0) {
                self.palette[c] = .{
                    .r = @intCast(@divTrunc(vol(&self.cubes[c], &self.mr), weight)),
                    .g = @intCast(@divTrunc(vol(&self.cubes[c], &self.mg), weight)),
                    .b = @intCast(@divTrunc(vol(&self.cubes[c], &self.mb), weight)),
                };
            } else {
                self.palette[c] = .{ .r = 0, .g = 0, .b = 0 };
            }
        }

        var sq_err: u64 = 0;
        for (pixels, 0..) |px, p| {
            const ir: usize = (@as(usize, px.r) >> 3) + 1;
            const ig: usize = (@as(usize, px.g) >> 3) + 1;
            const ib: usize = (@as(usize, px.b) >> 3) + 1;
            const label = self.tag[idx(ir, ig, ib)];
            out_indices[p] = label;

            const pal = self.palette[label];
            const dr: i64 = @as(i64, px.r) - @as(i64, pal.r);
            const dg: i64 = @as(i64, px.g) - @as(i64, pal.g);
            const db: i64 = @as(i64, px.b) - @as(i64, pal.b);
            sq_err += @intCast(dr * dr + dg * dg + db * db);
        }

        var h = std.hash.Fnv1a_64.init();
        h.update(std.mem.sliceAsBytes(self.palette[0..k]));
        h.update(out_indices[0..pixels.len]);

        return .{
            .palette_len = k,
            .total_sq_err = sq_err,
            .digest = h.final(),
        };
    }
};
