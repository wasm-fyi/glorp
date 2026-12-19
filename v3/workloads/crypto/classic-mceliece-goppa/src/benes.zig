//! 23-stage 4096-wire Benes permutation network and Bernstein control-bits solver.

const std = @import("std");
const gf12 = @import("gf12.zig");

pub const BENES_LAYERS: usize = 2 * gf12.M - 1; // 23
pub const BENES_HALF: usize = gf12.Q / 2; // 2048

pub const BenesNetwork = struct {
    /// Control bit per switch (23 layers x 2048 switches)
    bits: [BENES_LAYERS][BENES_HALF]u8,

    pub fn fromPermutation(self: *BenesNetwork, pi: *const [gf12.Q]u16, alloc: std.mem.Allocator) !void {
        // Compute inverse permutation so apply() yields pi directly
        var pi_inv: [gf12.Q]u16 = undefined;
        for (0..gf12.Q) |i| {
            pi_inv[pi[i]] = @intCast(i);
        }
        try self.solveRec(&pi_inv, 0, 0, gf12.M, alloc);
    }

    fn solveRec(
        self: *BenesNetwork,
        pi: []const u16,
        depth: usize,
        lo: usize,
        m_cur: usize,
        alloc: std.mem.Allocator,
    ) !void {
        if (m_cur == 1) {
            self.bits[depth][lo] = @intCast(pi[0] & 1);
            return;
        }
        const n: usize = @as(usize, 1) << @intCast(m_cur);
        const half = n >> 1;

        const pi_inv = try alloc.alloc(u16, n);
        defer alloc.free(pi_inv);
        for (0..n) |i| pi_inv[pi[i]] = @intCast(i);

        const visited = try alloc.alloc(bool, n);
        defer alloc.free(visited);
        @memset(visited, false);

        for (0..half) |start_pair| {
            const start = start_pair * 2;
            if (visited[start]) continue;
            var cur = start;
            while (!visited[cur]) {
                visited[cur] = true;
                visited[cur ^ 1] = true;
                self.bits[depth][lo + (cur >> 1)] = @intCast(cur & 1);
                const y = pi[cur];
                self.bits[depth + 2 * m_cur - 2][lo + (y >> 1)] = @intCast(y & 1);
                const cur2 = pi_inv[y ^ 1];
                if (visited[cur2]) break;
                cur = cur2 ^ 1;
            }
        }

        const p = try alloc.alloc(u16, half);
        defer alloc.free(p);
        const q = try alloc.alloc(u16, half);
        defer alloc.free(q);

        for (0..half) |j| {
            const fbit = self.bits[depth][lo + j];
            const y_top = pi[2 * j + fbit];
            const y_bot = pi[2 * j + (fbit ^ 1)];
            p[j] = y_top >> 1;
            q[j] = y_bot >> 1;
        }

        try self.solveRec(p, depth + 1, lo, m_cur - 1, alloc);
        try self.solveRec(q, depth + 1, lo + (half >> 1), m_cur - 1, alloc);
    }

    pub fn apply(self: *const BenesNetwork, out: *[gf12.Q]u16, alloc: std.mem.Allocator) !void {
        var arr: [gf12.Q]u16 = undefined;
        for (0..gf12.Q) |i| arr[i] = @intCast(i);
        try self.applyRec(&arr, 0, 0, gf12.M, alloc);
        out.* = arr;
    }

    fn applyRec(
        self: *const BenesNetwork,
        xs: []u16,
        depth: usize,
        lo: usize,
        m_cur: usize,
        alloc: std.mem.Allocator,
    ) !void {
        if (m_cur == 1) {
            if (self.bits[depth][lo] != 0) {
                const tmp = xs[0];
                xs[0] = xs[1];
                xs[1] = tmp;
            }
            return;
        }
        const half = @as(usize, 1) << @intCast(m_cur - 1);
        const top = try alloc.alloc(u16, half);
        defer alloc.free(top);
        const bot = try alloc.alloc(u16, half);
        defer alloc.free(bot);

        for (0..half) |j| {
            if (self.bits[depth][lo + j] != 0) {
                top[j] = xs[2 * j + 1];
                bot[j] = xs[2 * j];
            } else {
                top[j] = xs[2 * j];
                bot[j] = xs[2 * j + 1];
            }
        }

        try self.applyRec(top, depth + 1, lo, m_cur - 1, alloc);
        try self.applyRec(bot, depth + 1, lo + (half >> 1), m_cur - 1, alloc);

        const l_depth = depth + 2 * m_cur - 2;
        for (0..half) |k| {
            if (self.bits[l_depth][lo + k] != 0) {
                xs[2 * k] = bot[k];
                xs[2 * k + 1] = top[k];
            } else {
                xs[2 * k] = top[k];
                xs[2 * k + 1] = bot[k];
            }
        }
    }
};
