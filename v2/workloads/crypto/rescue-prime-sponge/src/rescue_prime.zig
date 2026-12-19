const std = @import("std");
const gf = @import("goldilocks.zig");

pub const WIDTH: usize = 12;
pub const RATE: usize = 8;
pub const CAPACITY: usize = 4;
pub const ROUNDS: usize = 7;

pub const RescuePrime = struct {
    mds: [WIDTH][WIDTH]u64,
    mds_inv: [WIDTH][WIDTH]u64,
    rc: [2 * ROUNDS][WIDTH]u64,

    pub fn init() RescuePrime {
        var self: RescuePrime = undefined;

        // Build Cauchy MDS matrix M[i][j] = 1 / (x_i + y_j) mod p.
        // Using signed offsets guarantees distinct poles and exercises sign-extension.
        for (0..WIDTH) |i| {
            const xi = gf.fromSignedDelta(@as(i16, @intCast(i)) - 20);
            for (0..WIDTH) |j| {
                const yj = gf.fromSignedDelta(@as(i16, @intCast(j)) + 30);
                self.mds[i][j] = gf.inv(gf.add(xi, yj));
            }
        }

        // Invert M via Gauss-Jordan in F_p so we can also verify diffusion invertibility.
        var aug: [WIDTH][2 * WIDTH]u64 = undefined;
        for (0..WIDTH) |i| {
            for (0..WIDTH) |j| {
                aug[i][j] = self.mds[i][j];
                aug[i][WIDTH + j] = if (i == j) 1 else 0;
            }
        }
        for (0..WIDTH) |col| {
            var pivot_row = col;
            while (pivot_row < WIDTH and aug[pivot_row][col] == 0) : (pivot_row += 1) {}
            if (pivot_row != col) {
                const tmp = aug[col];
                aug[col] = aug[pivot_row];
                aug[pivot_row] = tmp;
            }
            const inv_piv = gf.inv(aug[col][col]);
            for (0..2 * WIDTH) |k| {
                aug[col][k] = gf.mul(aug[col][k], inv_piv);
            }
            for (0..WIDTH) |r| {
                if (r == col) continue;
                const factor = aug[r][col];
                if (factor == 0) continue;
                for (0..2 * WIDTH) |k| {
                    aug[r][k] = gf.sub(aug[r][k], gf.mul(factor, aug[col][k]));
                }
            }
        }
        for (0..WIDTH) |i| {
            for (0..WIDTH) |j| {
                self.mds_inv[i][j] = aug[i][WIDTH + j];
            }
        }

        // Derive round constants deterministically via SHA3-256 ("RESCUE-PRIME-GL-RC").
        var hasher = std.crypto.hash.sha3.Sha3_256.init(.{});
        hasher.update("RESCUE-PRIME-GOLDILOCKS-V1");
        var seed: [32]u8 = undefined;
        hasher.final(&seed);

        for (0..2 * ROUNDS) |r| {
            for (0..WIDTH) |c| {
                var h = std.crypto.hash.sha3.Sha3_256.init(.{});
                h.update(&seed);
                const tag = [2]u8{ @intCast(r), @intCast(c) };
                h.update(&tag);
                var digest: [32]u8 = undefined;
                h.final(&digest);
                const raw = std.mem.readInt(u64, digest[0..8], .little);
                self.rc[r][c] = raw % gf.P;
            }
        }

        return self;
    }

    fn applyMds(mat: *const [WIDTH][WIDTH]u64, state: *[WIDTH]u64) void {
        var next: [WIDTH]u64 = undefined;
        for (0..WIDTH) |i| {
            var acc: u64 = 0;
            for (0..WIDTH) |j| {
                acc = gf.add(acc, gf.mul(mat[i][j], state[j]));
            }
            next[i] = acc;
        }
        state.* = next;
    }

    pub fn permute(self: *const RescuePrime, state: *[WIDTH]u64) void {
        for (0..ROUNDS) |r| {
            // Forward half-round: x^alpha -> MDS -> + RC[2r]
            for (0..WIDTH) |i| {
                state[i] = gf.sboxAlpha(state[i]);
            }
            applyMds(&self.mds, state);
            for (0..WIDTH) |i| {
                state[i] = gf.add(state[i], self.rc[2 * r][i]);
            }

            // Backward half-round: x^(alpha^-1) -> MDS -> + RC[2r+1]
            for (0..WIDTH) |i| {
                state[i] = gf.sboxAlphaInv(state[i]);
            }
            applyMds(&self.mds, state);
            for (0..WIDTH) |i| {
                state[i] = gf.add(state[i], self.rc[2 * r + 1][i]);
            }
        }
    }

    pub fn invertPermute(self: *const RescuePrime, state: *[WIDTH]u64) void {
        var r: usize = ROUNDS;
        while (r > 0) {
            r -= 1;
            for (0..WIDTH) |i| {
                state[i] = gf.sub(state[i], self.rc[2 * r + 1][i]);
            }
            applyMds(&self.mds_inv, state);
            for (0..WIDTH) |i| {
                state[i] = gf.sboxAlpha(state[i]);
            }

            for (0..WIDTH) |i| {
                state[i] = gf.sub(state[i], self.rc[2 * r][i]);
            }
            applyMds(&self.mds_inv, state);
            for (0..WIDTH) |i| {
                state[i] = gf.sboxAlphaInv(state[i]);
            }
        }
    }

    pub fn hashElements(self: *const RescuePrime, input: []const u64) [CAPACITY]u64 {
        var state: [WIDTH]u64 = @splat(0);
        state[RATE] = @intCast(input.len);

        var idx: usize = 0;
        while (idx < input.len) {
            const take = @min(RATE, input.len - idx);
            for (0..take) |i| {
                state[i] = gf.add(state[i], gf.canon(input[idx + i]));
            }
            if (take < RATE) {
                state[take] = gf.add(state[take], 1);
            }
            self.permute(&state);
            idx += take;
        }
        if (input.len % RATE == 0) {
            state[0] = gf.add(state[0], 1);
            self.permute(&state);
        }

        return state[0..CAPACITY].*;
    }
};
