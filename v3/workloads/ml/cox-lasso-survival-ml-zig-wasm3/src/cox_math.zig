const std = @import("std");

pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextUniform01(self: *SplitMix64) f64 {
        const u = self.nextU64() >> 11;
        return (@as(f64, @floatFromInt(u)) + 0.5) * (1.0 / 9007199254740992.0);
    }

    pub fn nextNormal(self: *SplitMix64) f64 {
        const r1 = @max(self.nextUniform01(), 1e-12);
        const r2 = self.nextUniform01();
        return @sqrt(-2.0 * @log(r1)) * @cos(2.0 * std.math.pi * r2);
    }
};

pub inline fn softThreshold(z: f64, gamma: f64) f64 {
    if (z > gamma) return z - gamma;
    if (z < -gamma) return z + gamma;
    return 0.0;
}

/// Column-major covariate matrix X (n x p) standardized to zero mean and unit L2/sqrt(n) variance.
pub const Cohort = struct {
    n: usize,
    p: usize,
    /// Column-major: x_col[j * n + i]
    x_col: []f64,
    time: []f64,
    status: []u8,
    /// Tied-time block boundaries: block b covers [block_start[b], block_start[b+1])
    n_blocks: usize,
    block_start: []usize,
    block_events: []f64,

    pub fn init(alloc: std.mem.Allocator, n: usize, p: usize) !Cohort {
        return .{
            .n = n,
            .p = p,
            .x_col = try alloc.alloc(f64, n * p),
            .time = try alloc.alloc(f64, n),
            .status = try alloc.alloc(u8, n),
            .n_blocks = 0,
            .block_start = try alloc.alloc(usize, n + 1),
            .block_events = try alloc.alloc(f64, n),
        };
    }

    /// Standardize each column of x_col to zero mean and unit sample std-dev.
    pub fn standardizeColumns(self: *Cohort) void {
        const n_f: f64 = @floatFromInt(self.n);
        for (0..self.p) |j| {
            const col = self.x_col[j * self.n .. (j + 1) * self.n];
            var sum: f64 = 0.0;
            for (col) |v| sum += v;
            const mean = sum / n_f;

            var sq: f64 = 0.0;
            for (col) |*v| {
                v.* -= mean;
                sq += v.* * v.*;
            }
            const sd = @sqrt(@max(sq / n_f, 1e-12));
            const inv_sd = 1.0 / sd;
            for (col) |*v| {
                v.* *= inv_sd;
            }
        }
    }

    /// Sort samples in non-decreasing order of survival time (events before censored on ties)
    /// and build Breslow tied-time blocks.
    pub fn sortAndBuildRiskBlocks(self: *Cohort, alloc: std.mem.Allocator) !void {
        const idx = try alloc.alloc(usize, self.n);
        for (0..self.n) |i| idx[i] = i;

        const Ctx = struct {
            t: []const f64,
            s: []const u8,
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                if (ctx.t[a] != ctx.t[b]) return ctx.t[a] < ctx.t[b];
                if (ctx.s[a] != ctx.s[b]) return ctx.s[a] > ctx.s[b];
                return a < b;
            }
        };
        std.sort.pdq(usize, idx, Ctx{ .t = self.time, .s = self.status }, Ctx.lessThan);

        const tmp_f = try alloc.alloc(f64, self.n);
        const tmp_u = try alloc.alloc(u8, self.n);

        for (0..self.n) |i| tmp_f[i] = self.time[idx[i]];
        @memcpy(self.time, tmp_f);

        for (0..self.n) |i| tmp_u[i] = self.status[idx[i]];
        @memcpy(self.status, tmp_u);

        for (0..self.p) |j| {
            const col = self.x_col[j * self.n .. (j + 1) * self.n];
            for (0..self.n) |i| tmp_f[i] = col[idx[i]];
            @memcpy(col, tmp_f);
        }

        // Build blocks of identical time
        var b: usize = 0;
        var i: usize = 0;
        while (i < self.n) {
            self.block_start[b] = i;
            const t_cur = self.time[i];
            var d_b: f64 = 0.0;
            while (i < self.n and self.time[i] == t_cur) {
                d_b += @floatFromInt(self.status[i]);
                i += 1;
            }
            self.block_events[b] = d_b;
            b += 1;
        }
        self.block_start[b] = self.n;
        self.n_blocks = b;
    }
};
