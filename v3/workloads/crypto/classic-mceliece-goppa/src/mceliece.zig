//! Classic McEliece-348864 KEM:
//!   - memory64 768x3488 binary parity-check matrix & systematic RREF [I_768 | T]
//!   - Shake256 domain-separated KeyGen, Encaps, Decaps
//!   - Alternant Goppa syndrome computation & Berlekamp-Massey decoder + root search

const std = @import("std");
const gf12 = @import("gf12.zig");
const benes = @import("benes.zig");

const Shake256 = std.crypto.hash.sha3.Shake256;

pub const ROW_WORDS: usize = (gf12.N + 63) / 64; // 55 u64 words per 3488-bit row
pub const PK_COLS: usize = gf12.K; // 2720
pub const PK_ROW_BYTES: usize = PK_COLS / 8; // 340
pub const SYND_BYTES: usize = gf12.MT / 8; // 96
pub const N_BYTES: usize = gf12.N / 8; // 436

pub const PublicKey = struct {
    /// 768 x 2720 systematic matrix T stored in memory64 as 768 rows of 340 bytes
    t_mat: []u8,
};

pub const SecretKey = struct {
    seed: [32]u8,
    g: [gf12.T + 1]gf12.Gf,
    net: benes.BenesNetwork,
    support: [gf12.N]gf12.Gf,
    s_rej: [N_BYTES]u8,
};

fn shakeDerive(domain: []const u8, seed: []const u8, out: []u8) void {
    var h = Shake256.init(.{});
    h.update(domain);
    h.update(seed);
    h.squeeze(out);
}

fn matGetBit(mat: []const u64, row: usize, col: usize) u1 {
    const w = mat[row * ROW_WORDS + (col >> 6)];
    return @intCast((w >> @intCast(col & 63)) & 1);
}

fn matSetBit(mat: []u64, row: usize, col: usize, bit: u1) void {
    const idx = row * ROW_WORDS + (col >> 6);
    const mask: u64 = @as(u64, 1) << @intCast(col & 63);
    if (bit != 0) {
        mat[idx] |= mask;
    } else {
        mat[idx] &= ~mask;
    }
}

/// Build 768 x 3488 parity-check matrix H and reduce to systematic form [I_768 | T].
fn buildSystematicMatrix(
    g: *const [gf12.T + 1]gf12.Gf,
    support: *const [gf12.N]gf12.Gf,
    pk_t: []u8,
    alloc: std.mem.Allocator,
) !bool {
    const h_mat = try alloc.alloc(u64, gf12.MT * ROW_WORDS);
    defer alloc.free(h_mat);
    @memset(h_mat, 0);

    var inv: [gf12.N]gf12.Gf = undefined;
    for (0..gf12.N) |j| {
        const gv = gf12.evalGoppa(g, support[j]);
        if (gv == 0) return false;
        inv[j] = gf12.gfInv(gv);
    }

    for (0..gf12.T) |i| {
        for (0..gf12.N) |j| {
            const val = inv[j];
            for (0..gf12.M) |b| {
                const bit: u1 = @intCast((val >> @intCast(b)) & 1);
                if (bit != 0) {
                    matSetBit(h_mat, i * gf12.M + b, j, 1);
                }
            }
            inv[j] = gf12.gfMul(inv[j], support[j]);
        }
    }

    // Binary Gaussian elimination over rows 0..767, pivot columns 0..767
    for (0..gf12.MT) |col| {
        var pivot: ?usize = null;
        for (col..gf12.MT) |r| {
            if (matGetBit(h_mat, r, col) != 0) {
                pivot = r;
                break;
            }
        }
        const p = pivot orelse return false;
        if (p != col) {
            const r_col = h_mat[col * ROW_WORDS .. (col + 1) * ROW_WORDS];
            const r_piv = h_mat[p * ROW_WORDS .. (p + 1) * ROW_WORDS];
            for (0..ROW_WORDS) |w| {
                const tmp = r_col[w];
                r_col[w] = r_piv[w];
                r_piv[w] = tmp;
            }
        }
        for (0..gf12.MT) |r| {
            if (r == col) continue;
            if (matGetBit(h_mat, r, col) != 0) {
                const dst = h_mat[r * ROW_WORDS .. (r + 1) * ROW_WORDS];
                const src = h_mat[col * ROW_WORDS .. (col + 1) * ROW_WORDS];
                for (0..ROW_WORDS) |w| dst[w] ^= src[w];
            }
        }
    }

    // Extract systematic right block T (columns 768..3487) into packed bytes
    // Note 768 = 12 * 64, which is cleanly u64-word-aligned at word 12!
    @memset(pk_t, 0);
    for (0..gf12.MT) |r| {
        const row_words = h_mat[r * ROW_WORDS .. (r + 1) * ROW_WORDS];
        const dst_row = pk_t[r * PK_ROW_BYTES .. (r + 1) * PK_ROW_BYTES];
        for (0..PK_ROW_BYTES) |b| {
            const col_word = 12 + (b >> 3);
            const shift: u6 = @intCast((b & 7) * 8);
            dst_row[b] = @truncate((row_words[col_word] >> shift) & 0xFF);
        }
    }
    return true;
}

pub fn keygen(seed: [32]u8, alloc: std.mem.Allocator) !struct { pk: PublicKey, sk: SecretKey } {
    var sk: SecretKey = undefined;
    sk.seed = seed;
    const pk_t = try alloc.alloc(u8, gf12.MT * PK_ROW_BYTES);

    var attempt: u32 = 0;
    while (attempt < 64) : (attempt += 1) {
        var in_buf: [36]u8 = undefined;
        @memcpy(in_buf[0..32], &seed);
        in_buf[32] = @truncate(attempt);
        in_buf[33] = @truncate(attempt >> 8);
        in_buf[34] = @truncate(attempt >> 16);
        in_buf[35] = @truncate(attempt >> 24);

        // Derive random bytes for Goppa polynomial, permutation, and implicit-rejection secret s
        var prg: [gf12.T * 2 + gf12.Q * 4 + N_BYTES]u8 = undefined;
        shakeDerive("MCELIECE-348864-KEYGEN", &in_buf, &prg);

        var f_poly: [gf12.T]gf12.Gf = undefined;
        for (0..gf12.T) |i| {
            const raw = @as(u16, prg[2 * i]) | (@as(u16, prg[2 * i + 1]) << 8);
            f_poly[i] = raw & 0x0FFF;
        }
        if (!gf12.genGoppaPoly(&sk.g, &f_poly)) continue;

        // Build random permutation pi of 0..4095 via Fisher-Yates
        var pi: [gf12.Q]u16 = undefined;
        for (0..gf12.Q) |i| pi[i] = @intCast(i);
        const perm_off = gf12.T * 2;
        var i: usize = gf12.Q;
        while (i > 1) {
            i -= 1;
            const boff = perm_off + i * 2;
            const rval = @as(u16, prg[boff]) | (@as(u16, prg[boff + 1]) << 8);
            const j = @as(usize, rval) % (i + 1);
            const tmp = pi[i];
            pi[i] = pi[j];
            pi[j] = tmp;
        }

        // Factor pi through 23-stage Benes network and evaluate it to derive support
        try sk.net.fromPermutation(&pi, alloc);
        var permuted: [gf12.Q]u16 = undefined;
        try sk.net.apply(&permuted, alloc);
        for (0..gf12.N) |j| {
            sk.support[j] = gf12.bitrev12(permuted[j]);
        }

        const s_off = gf12.T * 2 + gf12.Q * 4;
        @memcpy(&sk.s_rej, prg[s_off .. s_off + N_BYTES]);

        if (try buildSystematicMatrix(&sk.g, &sk.support, pk_t, alloc)) {
            return .{ .pk = .{ .t_mat = pk_t }, .sk = sk };
        }
    }
    return error.KeygenFailed;
}

fn fixedWeightVector(seed: [32]u8, e_out: *[N_BYTES]u8) void {
    var stream: [gf12.T * 4]u8 = undefined;
    shakeDerive("MCELIECE-348864-FIXEDWEIGHT", &seed, &stream);

    var pos: [gf12.T]u16 = undefined;
    var count: usize = 0;
    var idx: usize = 0;
    while (count < gf12.T) {
        if (idx + 2 > stream.len) {
            var next_seed: [32]u8 = undefined;
            shakeDerive("MCELIECE-348864-REHASH", &stream, &next_seed);
            shakeDerive("MCELIECE-348864-FIXEDWEIGHT", &next_seed, &stream);
            idx = 0;
        }
        const cand = (@as(u16, stream[idx]) | (@as(u16, stream[idx + 1]) << 8)) & 0x0FFF;
        idx += 2;
        if (cand >= gf12.N) continue;
        var dup = false;
        for (0..count) |k| {
            if (pos[k] == cand) {
                dup = true;
                break;
            }
        }
        if (!dup) {
            pos[count] = cand;
            count += 1;
        }
    }

    @memset(e_out, 0);
    for (0..gf12.T) |k| {
        const p = pos[k];
        e_out[p >> 3] |= @as(u8, 1) << @intCast(p & 7);
    }
}

fn syndromeMultiply(pk: *const PublicKey, e: *const [N_BYTES]u8, c_out: *[SYND_BYTES]u8) void {
    @memset(c_out, 0);
    const e_tail = e[SYND_BYTES..N_BYTES];
    for (0..gf12.MT) |r| {
        const t_row = pk.t_mat[r * PK_ROW_BYTES .. (r + 1) * PK_ROW_BYTES];
        var parity: u8 = (e[r >> 3] >> @intCast(r & 7)) & 1;
        var xor_acc: u8 = 0;
        for (0..PK_ROW_BYTES) |b| {
            xor_acc ^= @popCount(t_row[b] & e_tail[b]) & 1;
        }
        parity ^= xor_acc & 1;
        if (parity != 0) {
            c_out[r >> 3] |= @as(u8, 1) << @intCast(r & 7);
        }
    }
}

pub fn encaps(pk: *const PublicKey, m_seed: [32]u8) struct { ct: [SYND_BYTES]u8, ss: [32]u8 } {
    var e: [N_BYTES]u8 = undefined;
    fixedWeightVector(m_seed, &e);
    var ct: [SYND_BYTES]u8 = undefined;
    syndromeMultiply(pk, &e, &ct);

    var k_in: [1 + N_BYTES + SYND_BYTES]u8 = undefined;
    k_in[0] = 1;
    @memcpy(k_in[1 .. 1 + N_BYTES], &e);
    @memcpy(k_in[1 + N_BYTES ..], &ct);

    var ss: [32]u8 = undefined;
    shakeDerive("MCELIECE-348864-K", &k_in, &ss);
    return .{ .ct = ct, .ss = ss };
}

/// Berlekamp-Massey over GF(2^12) on 2*T = 128 syndromes -> reversed Goppa locator sigma(x).
fn berlekampMassey(s: *const [2 * gf12.T]gf12.Gf, sigma_out: *[gf12.T + 1]gf12.Gf) usize {
    var c: [gf12.T + 1]gf12.Gf = @splat(0);
    var b: [gf12.T + 1]gf12.Gf = @splat(0);
    c[0] = 1;
    b[0] = 1;

    var l_cur: usize = 0;
    var m: usize = 1;
    var b_discr: gf12.Gf = 1;

    for (0..2 * gf12.T) |n| {
        var d: gf12.Gf = s[n];
        for (1..l_cur + 1) |i| {
            d ^= gf12.gfMul(c[i], s[n - i]);
        }
        if (d == 0) {
            m += 1;
        } else {
            const t_poly = c;
            const coef = gf12.gfFrac(b_discr, d);
            for (m..gf12.T + 1) |i| {
                c[i] ^= gf12.gfMul(coef, b[i - m]);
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

    for (0..gf12.T + 1) |i| {
        sigma_out[i] = c[gf12.T - i];
    }
    return l_cur;
}

pub fn decaps(sk: *const SecretKey, pk: *const PublicKey, ct: *const [SYND_BYTES]u8) struct { ok: bool, ss: [32]u8, weight: usize } {
    var v: [N_BYTES]u8 = @splat(0);
    @memcpy(v[0..SYND_BYTES], ct);

    // Compute 2*T = 128 alternant Goppa syndromes s_k = sum_j v_j * alpha_j^k / g(alpha_j)^2
    var synd: [2 * gf12.T]gf12.Gf = @splat(0);
    for (0..gf12.MT) |j| {
        if (((v[j >> 3] >> @intCast(j & 7)) & 1) == 0) continue;
        const a = sk.support[j];
        const gv = gf12.evalGoppa(&sk.g, a);
        var cur = gf12.gfInv(gf12.gfSq(gv));
        for (0..2 * gf12.T) |k| {
            synd[k] ^= cur;
            cur = gf12.gfMul(cur, a);
        }
    }

    var sigma: [gf12.T + 1]gf12.Gf = undefined;
    const deg = berlekampMassey(&synd, &sigma);

    // Root finding (Chien evaluation across support[0..3487])
    var e_rec: [N_BYTES]u8 = @splat(0);
    var weight: usize = 0;
    for (0..gf12.N) |j| {
        if (gf12.evalGoppa(&sigma, sk.support[j]) == 0) {
            e_rec[j >> 3] |= @as(u8, 1) << @intCast(j & 7);
            weight += 1;
        }
    }

    // Re-encrypt check: H_sys * e_rec == ct and weight == T
    var ct_check: [SYND_BYTES]u8 = undefined;
    syndromeMultiply(pk, &e_rec, &ct_check);

    var match_ok = (deg == gf12.T) and (weight == gf12.T);
    if (match_ok) {
        for (0..SYND_BYTES) |i| {
            if (ct_check[i] != ct[i]) {
                match_ok = false;
                break;
            }
        }
    }

    var k_in: [1 + N_BYTES + SYND_BYTES]u8 = undefined;
    if (match_ok) {
        k_in[0] = 1;
        @memcpy(k_in[1 .. 1 + N_BYTES], &e_rec);
    } else {
        k_in[0] = 0;
        @memcpy(k_in[1 .. 1 + N_BYTES], &sk.s_rej);
    }
    @memcpy(k_in[1 + N_BYTES ..], ct);

    var ss: [32]u8 = undefined;
    shakeDerive("MCELIECE-348864-K", &k_in, &ss);
    return .{ .ok = match_ok, .ss = ss, .weight = weight };
}
