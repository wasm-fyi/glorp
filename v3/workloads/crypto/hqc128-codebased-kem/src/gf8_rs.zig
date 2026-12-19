//! GF(2^8) (x^8 + x^4 + x^3 + x^2 + 1) and [46, 16, 31] Reed-Solomon Codec.

pub const RS_N: usize = 46;
pub const RS_K: usize = 16;
pub const RS_DELTA: usize = 15;
pub const RS_2DELTA: usize = 30;

pub const RsError = error{
    TooManyErrors,
    ChienRootMismatch,
    ZeroForneyDenominator,
};

const Tables = struct {
    exp: [512]u8,
    log: [256]u8,
    gen: [RS_2DELTA + 1]u8,
};

const TABLES: Tables = blk: {
    @setEvalBranchQuota(10000);
    var exp: [512]u8 = @splat(0);
    var log: [256]u8 = @splat(0);
    var x: u16 = 1;
    for (0..255) |i| {
        exp[i] = @truncate(x);
        exp[i + 255] = @truncate(x);
        log[x] = @intCast(i);
        x <<= 1;
        if ((x & 0x100) != 0) x ^= 0x11D;
    }

    var g: [RS_2DELTA + 1]u8 = @splat(0);
    g[0] = 1;
    var deg: usize = 0;
    for (1..RS_2DELTA + 1) |i| {
        const root = exp[i];
        var j: usize = deg + 1;
        while (j > 0) : (j -= 1) {
            const p = if (g[j] == 0 or root == 0) 0 else exp[@as(usize, log[g[j]]) + @as(usize, log[root])];
            g[j] = g[j - 1] ^ p;
        }
        g[0] = if (g[0] == 0 or root == 0) 0 else exp[@as(usize, log[g[0]]) + @as(usize, log[root])];
        deg += 1;
    }
    break :blk .{ .exp = exp, .log = log, .gen = g };
};

inline fn gfMul(a: u8, b: u8) u8 {
    if (a == 0 or b == 0) return 0;
    return TABLES.exp[@as(usize, TABLES.log[a]) + @as(usize, TABLES.log[b])];
}

inline fn gfInv(a: u8) u8 {
    return TABLES.exp[255 - @as(usize, TABLES.log[a])];
}

pub fn rsEncode(msg: *const [RS_K]u8, cw_out: *[RS_N]u8) void {
    var rem: [RS_2DELTA]u8 = @splat(0);
    var idx: usize = RS_K;
    while (idx > 0) {
        idx -= 1;
        const fb = msg[idx] ^ rem[RS_2DELTA - 1];
        var j: usize = RS_2DELTA - 1;
        while (j > 0) : (j -= 1) {
            rem[j] = rem[j - 1] ^ gfMul(fb, TABLES.gen[j]);
        }
        rem[0] = gfMul(fb, TABLES.gen[0]);
    }
    @memcpy(cw_out[0..RS_2DELTA], &rem);
    @memcpy(cw_out[RS_2DELTA..RS_N], msg);
}

pub fn rsDecode(rx: *const [RS_N]u8, msg_out: *[RS_K]u8) RsError!void {
    var s: [RS_2DELTA]u8 = @splat(0);
    var any_nz = false;
    for (0..RS_2DELTA) |j| {
        const a = TABLES.exp[j + 1];
        var val: u8 = 0;
        var k: usize = RS_N;
        while (k > 0) {
            k -= 1;
            val = gfMul(val, a) ^ rx[k];
        }
        s[j] = val;
        if (val != 0) any_nz = true;
    }

    if (!any_nz) {
        @memcpy(msg_out, rx[RS_2DELTA..RS_N]);
        return;
    }

    // Berlekamp-Massey
    var c: [RS_2DELTA + 1]u8 = @splat(0);
    var b: [RS_2DELTA + 1]u8 = @splat(0);
    c[0] = 1;
    b[0] = 1;
    var l_cur: usize = 0;
    var m: usize = 1;
    var b_discr: u8 = 1;

    for (0..RS_2DELTA) |n| {
        var d = s[n];
        for (1..l_cur + 1) |i| {
            d ^= gfMul(c[i], s[n - i]);
        }
        if (d == 0) {
            m += 1;
        } else {
            const t_poly = c;
            const coef = gfMul(d, gfInv(b_discr));
            for (m..RS_2DELTA + 1) |i| {
                c[i] ^= gfMul(coef, b[i - m]);
            }
            if (2 * l_cur <= n) {
                l_cur = n + 1 - l_cur;
                b = t_poly;
                b_discr = d;
                m = 1;
            } else {
                m += 1;
            }
        }
    }

    if (l_cur > RS_DELTA) return error.TooManyErrors;

    // Chien search
    var err_pos: [RS_DELTA]usize = undefined;
    var err_cnt: usize = 0;
    for (0..RS_N) |i| {
        const x_inv = TABLES.exp[(255 - i) % 255];
        var val: u8 = 0;
        var k: usize = l_cur + 1;
        while (k > 0) {
            k -= 1;
            val = gfMul(val, x_inv) ^ c[k];
        }
        if (val == 0) {
            if (err_cnt >= RS_DELTA) return error.TooManyErrors;
            err_pos[err_cnt] = i;
            err_cnt += 1;
        }
    }

    if (err_cnt != l_cur) return error.ChienRootMismatch;

    // Omega(x) = S(x) * C(x) mod x^30
    var omega: [RS_2DELTA]u8 = @splat(0);
    for (0..RS_2DELTA) |i| {
        for (0..l_cur + 1) |j| {
            if (i + j < RS_2DELTA) {
                omega[i + j] ^= gfMul(s[i], c[j]);
            }
        }
    }

    var corrected = rx.*;
    for (0..err_cnt) |idx| {
        const pos = err_pos[idx];
        const x_inv = TABLES.exp[(255 - pos) % 255];
        var num: u8 = 0;
        var k: usize = RS_2DELTA;
        while (k > 0) {
            k -= 1;
            num = gfMul(num, x_inv) ^ omega[k];
        }

        var den: u8 = 0;
        const x_inv2 = gfMul(x_inv, x_inv);
        var xp: u8 = 1;
        var odd: usize = 1;
        while (odd <= l_cur) : (odd += 2) {
            den ^= gfMul(c[odd], xp);
            xp = gfMul(xp, x_inv2);
        }
        if (den == 0) return error.ZeroForneyDenominator;
        corrected[pos] ^= gfMul(num, gfInv(den));
    }

    @memcpy(msg_out, corrected[RS_2DELTA..RS_N]);
}
