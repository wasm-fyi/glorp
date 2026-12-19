const std = @import("std");

pub fn MontCtx(comptime NLIMBS: usize) type {
    return struct {
        const Self = @This();
        pub const Limbs = [NLIMBS]u64;

        mod: Limbs,
        n0_inv: u64,
        r1_mont: Limbs, // R mod mod
        r2_mont: Limbs, // R^2 mod mod

        pub fn gte(a: Limbs, b: Limbs) bool {
            var i: usize = NLIMBS;
            while (i > 0) {
                i -= 1;
                if (a[i] != b[i]) return a[i] > b[i];
            }
            return true;
        }

        pub fn addMod(self: *const Self, a: Limbs, b: Limbs) Limbs {
            var res: Limbs = undefined;
            var carry: u64 = 0;
            for (0..NLIMBS) |i| {
                const s: u128 = @as(u128, a[i]) + b[i] + carry;
                res[i] = @truncate(s);
                carry = @truncate(s >> 64);
            }
            if (carry != 0 or gte(res, self.mod)) {
                var borrow: u64 = 0;
                for (0..NLIMBS) |i| {
                    const sub_val: u128 = @as(u128, self.mod[i]) + borrow;
                    const diff: u128 = (@as(u128, res[i]) +% (@as(u128, 1) << 64)) - sub_val;
                    const under = @as(u64, @intFromBool(@as(u128, res[i]) < sub_val));
                    res[i] = @truncate(diff);
                    borrow = under;
                }
            }
            return res;
        }

        pub fn subMod(self: *const Self, a: Limbs, b: Limbs) Limbs {
            var res: Limbs = undefined;
            var borrow: u64 = 0;
            for (0..NLIMBS) |i| {
                const sub_val: u128 = @as(u128, b[i]) + borrow;
                const under = @as(u64, @intFromBool(@as(u128, a[i]) < sub_val));
                res[i] = @truncate((@as(u128, a[i]) +% (@as(u128, 1) << 64)) - sub_val);
                borrow = under;
            }
            if (borrow != 0) {
                var carry: u64 = 0;
                for (0..NLIMBS) |i| {
                    const s: u128 = @as(u128, res[i]) + self.mod[i] + carry;
                    res[i] = @truncate(s);
                    carry = @truncate(s >> 64);
                }
            }
            return res;
        }

        pub fn init(mod: Limbs) Self {
            // Compute -mod[0]^(-1) mod 2^64 via Newton's method
            const m0 = mod[0];
            var inv: u64 = 1;
            for (0..6) |_| {
                inv = inv *% (2 -% m0 *% inv);
            }
            const n0_inv = 0 -% inv;

            var ctx = Self{
                .mod = mod,
                .n0_inv = n0_inv,
                .r1_mont = @splat(0),
                .r2_mont = @splat(0),
            };

            // R mod mod = (2^(64*NLIMBS) - mod) if >= mod, computed by doubling 1
            var x: Limbs = @splat(0);
            x[0] = 1;
            for (0..(NLIMBS * 64)) |_| {
                x = ctx.addMod(x, x);
            }
            ctx.r1_mont = x;

            for (0..(NLIMBS * 64)) |_| {
                x = ctx.addMod(x, x);
            }
            ctx.r2_mont = x;

            return ctx;
        }

        /// CIOS 64-bit Montgomery multiplication: returns a * b * R^(-1) mod mod
        pub fn montMul(self: *const Self, a: Limbs, b: Limbs) Limbs {
            var t: [NLIMBS + 2]u64 = @splat(0);

            for (0..NLIMBS) |i| {
                var c: u64 = 0;
                for (0..NLIMBS) |j| {
                    const prod: u128 = @as(u128, a[i]) * b[j] + t[j] + c;
                    t[j] = @truncate(prod);
                    c = @truncate(prod >> 64);
                }
                const s_hi: u128 = @as(u128, t[NLIMBS]) + c;
                t[NLIMBS] = @truncate(s_hi);
                t[NLIMBS + 1] = @truncate(s_hi >> 64);

                const m: u64 = t[0] *% self.n0_inv;
                const p0: u128 = @as(u128, m) * self.mod[0] + t[0];
                c = @truncate(p0 >> 64);

                for (1..NLIMBS) |j| {
                    const prod: u128 = @as(u128, m) * self.mod[j] + t[j] + c;
                    t[j - 1] = @truncate(prod);
                    c = @truncate(prod >> 64);
                }
                const s_end: u128 = @as(u128, t[NLIMBS]) + c;
                t[NLIMBS - 1] = @truncate(s_end);
                t[NLIMBS] = t[NLIMBS + 1] + @as(u64, @truncate(s_end >> 64));
                t[NLIMBS + 1] = 0;
            }

            var res: Limbs = undefined;
            @memcpy(&res, t[0..NLIMBS]);
            if (t[NLIMBS] != 0 or gte(res, self.mod)) {
                var borrow: u64 = 0;
                for (0..NLIMBS) |i| {
                    const sub_val: u128 = @as(u128, self.mod[i]) + borrow;
                    const under = @as(u64, @intFromBool(@as(u128, res[i]) < sub_val));
                    res[i] = @truncate((@as(u128, res[i]) +% (@as(u128, 1) << 64)) - sub_val);
                    borrow = under;
                }
            }
            return res;
        }

        pub fn toMont(self: *const Self, a: Limbs) Limbs {
            return self.montMul(a, self.r2_mont);
        }

        pub fn fromMont(self: *const Self, a: Limbs) Limbs {
            var one: Limbs = @splat(0);
            one[0] = 1;
            return self.montMul(a, one);
        }

        /// Constant-time 5-bit windowed exponentiation using a 32-entry memory64 table.
        pub fn powWindow5(self: *const Self, base: Limbs, exp: Limbs, table: *[32]Limbs) Limbs {
            const base_m = self.toMont(base);
            table[0] = self.r1_mont; // 1 in Montgomery domain
            table[1] = base_m;
            for (2..32) |k| {
                table[k] = self.montMul(table[k - 1], base_m);
            }

            var acc = self.r1_mont;
            const total_bits: usize = NLIMBS * 64;
            const top_rem: usize = total_bits % 5; // 2048 % 5 = 3

            // Process top partial window if NLIMBS*64 not divisible by 5
            var bit_pos: usize = total_bits;
            if (top_rem > 0) {
                var w: usize = 0;
                for (0..top_rem) |_| {
                    bit_pos -= 1;
                    const limb_idx = bit_pos >> 6;
                    const bit_idx: u6 = @intCast(bit_pos & 63);
                    w = (w << 1) | @as(usize, @truncate((exp[limb_idx] >> bit_idx) & 1));
                }
                acc = ctSelect32(table, w);
            }

            while (bit_pos >= 5) {
                for (0..5) |_| {
                    acc = self.montMul(acc, acc);
                }
                var w: usize = 0;
                for (0..5) |_| {
                    bit_pos -= 1;
                    const limb_idx = bit_pos >> 6;
                    const bit_idx: u6 = @intCast(bit_pos & 63);
                    w = (w << 1) | @as(usize, @truncate((exp[limb_idx] >> bit_idx) & 1));
                }
                const chosen = ctSelect32(table, w);
                acc = self.montMul(acc, chosen);
            }

            return self.fromMont(acc);
        }

        fn ctSelect32(table: *const [32]Limbs, idx: usize) Limbs {
            var out: Limbs = @splat(0);
            for (0..32) |k| {
                const mask: u64 = 0 -% @as(u64, @intFromBool(k == idx));
                for (0..NLIMBS) |j| {
                    out[j] |= table[k][j] & mask;
                }
            }
            return out;
        }

        /// Fast public exponentiation for small e (e.g. 65537 = 2^16 + 1)
        pub fn pow65537(self: *const Self, base: Limbs) Limbs {
            const base_m = self.toMont(base);
            var acc = base_m;
            for (0..16) |_| {
                acc = self.montMul(acc, acc);
            }
            acc = self.montMul(acc, base_m);
            return self.fromMont(acc);
        }
    };
}

pub fn mul32x32To64(a: [32]u64, b: [32]u64) [64]u64 {
    var out: [64]u64 = @splat(0);
    for (0..32) |i| {
        var c: u64 = 0;
        for (0..32) |j| {
            const prod: u128 = @as(u128, a[i]) * b[j] + out[i + j] + c;
            out[i + j] = @truncate(prod);
            c = @truncate(prod >> 64);
        }
        out[i + 32] = c;
    }
    return out;
}
