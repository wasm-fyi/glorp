const p = @import("params.zig");
const pm = @import("poly_mul.zig");

fn polyCswap(a: *[p.N]u16, b: *[p.N]u16) void {
    for (0..p.N) |i| {
        const t = a[i];
        a[i] = b[i];
        b[i] = t;
    }
}

/// Computes a^-1 mod (3, Phi_N) where Phi_N = 1 + x + ... + x^(N-1).
/// Uses the NTRU almost-inverse algorithm in Z_3[x] over Phi_N.
pub fn polyS3Inv(a: *const p.Poly, out: *p.Poly) void {
    var f: [p.N]u16 = @splat(1); // Phi_N
    var g: [p.N]u16 = @splat(0);
    var v: [p.N]u16 = @splat(0);
    var r: [p.N]u16 = @splat(0);

    const c_last = p.mod3(a.coeffs[p.N - 1]);
    for (0..p.N) |i| {
        g[i] = p.mod3(p.mod3(a.coeffs[i]) + (3 - c_last));
    }
    r[0] = 1;

    var deg_f: i32 = @intCast(p.N - 1);
    var deg_g: i32 = @intCast(p.N - 1);
    while (deg_g >= 0 and g[@intCast(deg_g)] == 0) : (deg_g -= 1) {}
    var k: usize = 0;

    while (deg_g > 0) {
        if (g[0] != 0) {
            if (deg_f > deg_g) {
                polyCswap(&f, &g);
                polyCswap(&v, &r);
                const tmp = deg_f;
                deg_f = deg_g;
                deg_g = tmp;
            }
            const factor = p.mod3(g[0] * f[0]);
            for (0..p.N) |i| {
                g[i] = p.mod3(g[i] + (3 - p.mod3(factor * f[i])));
                r[i] = p.mod3(r[i] + (3 - p.mod3(factor * v[i])));
            }
        }
        // g[0] == 0: divide g by x, multiply v by x mod (x^N - 1)
        for (0..p.N - 1) |i| g[i] = g[i + 1];
        g[p.N - 1] = 0;
        const v_last = v[p.N - 1];
        var j: usize = p.N - 1;
        while (j > 0) : (j -= 1) v[j] = v[j - 1];
        v[0] = v_last;
        k += 1;

        var d: i32 = deg_g - 1;
        if (d < 0) d = 0;
        while (d >= 0 and g[@intCast(d)] == 0) : (d -= 1) {}
        deg_g = d;
    }

    // Now g is constant g[0] != 0 and a * r ≡ g[0] * x^k (mod Phi_N, 3).
    const g0_inv = g[0]; // in Z_3*, x^-1 == x
    const shift = k % p.N;
    for (0..p.N) |i| {
        out.coeffs[i] = p.mod3(r[(i + shift) % p.N] * g0_inv);
    }
    const last = out.coeffs[p.N - 1];
    for (0..p.N) |i| {
        out.coeffs[i] = p.mod3(out.coeffs[i] + (3 - last));
    }
}

/// Computes a^-1 mod (2, Phi_N) using almost-inverse over Z_2[x].
pub fn polyR2Inv(a: *const p.Poly, out: *p.Poly) void {
    var f: [p.N]u8 = @splat(1); // Phi_N
    var g: [p.N]u8 = @splat(0);
    var v: [p.N]u8 = @splat(0);
    var r: [p.N]u8 = @splat(0);

    const c_last: u8 = @intCast(a.coeffs[p.N - 1] & 1);
    for (0..p.N) |i| {
        g[i] = @as(u8, @intCast(a.coeffs[i] & 1)) ^ c_last;
    }
    r[0] = 1;

    var deg_f: i32 = @intCast(p.N - 1);
    var deg_g: i32 = @intCast(p.N - 1);
    while (deg_g >= 0 and g[@intCast(deg_g)] == 0) : (deg_g -= 1) {}
    var k: usize = 0;

    while (deg_g > 0) {
        if (g[0] != 0) {
            if (deg_f > deg_g) {
                const tf = f;
                f = g;
                g = tf;
                const tv = v;
                v = r;
                r = tv;
                const td = deg_f;
                deg_f = deg_g;
                deg_g = td;
            }
            for (0..p.N) |i| {
                g[i] ^= f[i];
                r[i] ^= v[i];
            }
        }
        for (0..p.N - 1) |i| g[i] = g[i + 1];
        g[p.N - 1] = 0;
        const v_last = v[p.N - 1];
        var j: usize = p.N - 1;
        while (j > 0) : (j -= 1) v[j] = v[j - 1];
        v[0] = v_last;
        k += 1;

        var d: i32 = deg_g - 1;
        if (d < 0) d = 0;
        while (d >= 0 and g[@intCast(d)] == 0) : (d -= 1) {}
        deg_g = d;
    }

    const shift = k % p.N;
    for (0..p.N) |i| {
        out.coeffs[i] = v_or_r(r[(i + shift) % p.N]);
    }
}

inline fn v_or_r(x: u8) u16 {
    return x & 1;
}

/// Computes a^-1 mod (2^13, Phi_N) via Newton-Hensel lifting from mod 2.
pub fn polyRqInv(a: *const p.Poly, out: *p.Poly) void {
    var ai2: p.Poly = undefined;
    polyR2Inv(a, &ai2);

    var b: p.Poly = undefined;
    var c: p.Poly = undefined;

    // Hensel lifting: 2 -> 4 -> 16 -> 256 -> 8192
    for (0..4) |_| {
        pm.polyMulRq(a, &ai2, &b);
        for (0..p.N) |i| {
            b.coeffs[i] = (0 -% b.coeffs[i]) & p.Q_MASK;
        }
        b.coeffs[0] = (b.coeffs[0] +% 2) & p.Q_MASK;
        pm.polyMulRq(&ai2, &b, &c);
        ai2 = c;
    }

    out.* = ai2;
}
