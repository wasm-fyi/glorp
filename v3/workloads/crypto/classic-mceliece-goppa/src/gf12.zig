//! GF(2^12) arithmetic mod (z^12 + z^3 + 1) and degree-64 Goppa polynomial tools
//! for Classic McEliece-348864 (m = 12, n = 3488, t = 64).

pub const M: usize = 12;
pub const Q: usize = 1 << M; // 4096
pub const N: usize = 3488;
pub const T: usize = 64;
pub const MT: usize = M * T; // 768
pub const K: usize = N - MT; // 2720

pub const Gf = u16;
const GF_MASK: u16 = 0x0FFF;

/// Multiply in GF(2^12) modulo z^12 + z^3 + 1.
pub fn gfMul(in0: Gf, in1: Gf) Gf {
    var tmp: u32 = 0;
    const t0: u32 = in0;
    const t1: u32 = in1;

    tmp = t0 * (t1 & 1);
    var i: u5 = 1;
    while (i < 12) : (i += 1) {
        tmp ^= (t0 * (t1 & (@as(u32, 1) << i)));
    }

    var t: u32 = tmp & 0x7FC000;
    tmp ^= t >> 9;
    tmp ^= t >> 12;

    t = tmp & 0x3000;
    tmp ^= t >> 9;
    tmp ^= t >> 12;

    return @as(Gf, @truncate(tmp & GF_MASK));
}

pub fn gfSq(a: Gf) Gf {
    return gfMul(a, a);
}

pub fn gfInv(in_val: Gf) Gf {
    var acc: Gf = 1;
    var base: Gf = in_val;
    var e: u16 = 4094;
    while (e > 0) : (e >>= 1) {
        if ((e & 1) != 0) acc = gfMul(acc, base);
        base = gfSq(base);
    }
    return acc;
}

pub fn gfFrac(den: Gf, num: Gf) Gf {
    return gfMul(gfInv(den), num);
}

/// Evaluate g(a) where g[0] + g[1]*x + ... + g[T]*x^T (monic with g[T] = 1).
pub fn evalGoppa(g: *const [T + 1]Gf, a: Gf) Gf {
    var r: Gf = g[T];
    var i: usize = T;
    while (i > 0) {
        i -= 1;
        r = gfMul(r, a) ^ g[i];
    }
    return r;
}

/// Polynomial multiplication in GF(2^12)[y] / (y^64 + y^3 + y + z).
fn polyMulModPentanomial(out: *[T]Gf, in0: *const [T]Gf, in1: *const [T]Gf) void {
    var prod: [T * 2 - 1]Gf = @splat(0);
    for (0..T) |i| {
        if (in0[i] == 0) continue;
        for (0..T) |j| {
            prod[i + j] ^= gfMul(in0[i], in1[j]);
        }
    }
    // Reduce modulo y^64 + y^3 + y + z (z = 2 in GF(2^12))
    var i: usize = (T - 1) * 2;
    while (i >= T) : (i -= 1) {
        const c = prod[i];
        if (c != 0) {
            prod[i - T + 3] ^= c;
            prod[i - T + 1] ^= c;
            prod[i - T + 0] ^= gfMul(c, 2);
        }
    }
    for (0..T) |k| out[k] = prod[k];
}

/// Generate irreducible monic Goppa polynomial g(x) of degree T = 64 from f in GF(2^12)[y]/F(y).
pub fn genGoppaPoly(g_out: *[T + 1]Gf, f: *const [T]Gf) bool {
    var mat: [T + 1][T]Gf = undefined;

    // Row 0 = 1
    for (0..T) |j| mat[0][j] = 0;
    mat[0][0] = 1;

    // Row 1 = f
    for (0..T) |j| mat[1][j] = f[j];

    // Row i = f^i mod F(y)
    for (2..T + 1) |i| {
        polyMulModPentanomial(&mat[i], &mat[i - 1], f);
    }

    // Gaussian elimination on columns j = 0..T-1 across rows 0..T
    for (0..T) |j| {
        var k = j + 1;
        while (k < T) : (k += 1) {
            const mask: Gf = if (mat[j][j] == 0) 0xFFFF else 0;
            for (j..T + 1) |r| {
                mat[r][j] ^= mat[r][k] & mask;
            }
        }
        if (mat[j][j] == 0) return false;
        const inv = gfInv(mat[j][j]);
        for (j..T + 1) |r| {
            mat[r][j] = gfMul(mat[r][j], inv);
        }
        for (0..T) |k2| {
            if (k2 != j and mat[j][k2] != 0) {
                const t = mat[j][k2];
                for (j..T + 1) |r| {
                    mat[r][k2] ^= gfMul(mat[r][j], t);
                }
            }
        }
    }

    for (0..T) |i| g_out[i] = mat[T][i];
    g_out[T] = 1;
    return true;
}

pub fn bitrev12(a: u16) u16 {
    var r: u16 = 0;
    var x = a;
    for (0..12) |_| {
        r = (r << 1) | (x & 1);
        x >>= 1;
    }
    return r;
}
