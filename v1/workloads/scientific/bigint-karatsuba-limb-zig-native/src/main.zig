// Multi-limb base-2^15 big integer Karatsuba multiplication with carry propagation.

const N = 16;
const HALF = N / 2;
const BASE: u32 = 1 << 15;
const MASK: u32 = BASE - 1;

fn schoolbookMul(a: []const u32, b: []const u32, out: []u32) void {
    for (0..a.len + b.len) |i| out[i] = 0;
    for (0..a.len) |i| {
        const ai = a[i];
        for (0..b.len) |j| {
            out[i + j] +%= ai *% b[j];
        }
    }
}

fn karatsuba16(a: *const [N]u32, b: *const [N]u32, out: *[2 * N]u32) void {
    var z0: [N]u32 = undefined;
    var z2: [N]u32 = undefined;
    var z1: [N]u32 = undefined;
    var a_sum: [HALF]u32 = undefined;
    var b_sum: [HALF]u32 = undefined;

    schoolbookMul(a[0..HALF], b[0..HALF], &z0);
    schoolbookMul(a[HALF..N], b[HALF..N], &z2);
    for (0..HALF) |i| {
        a_sum[i] = a[i] +% a[i + HALF];
        b_sum[i] = b[i] +% b[i + HALF];
    }
    schoolbookMul(&a_sum, &b_sum, &z1);

    for (0..2 * N) |i| out[i] = 0;
    @memcpy(out[0..N], z0[0..N]);
    @memcpy(out[N .. 2 * N], z2[0..N]);

    for (0..N) |i| {
        const mid = z1[i] -% z0[i] -% z2[i];
        out[i + HALF] +%= mid;
    }

    var carry: u32 = 0;
    for (0..2 * N) |i| {
        const sum = out[i] +% carry;
        out[i] = sum & MASK;
        carry = sum >> 15;
    }
}

export fn benchmark() u32 {
    var a: [N]u32 = undefined;
    var b: [N]u32 = undefined;
    var prod: [2 * N]u32 = undefined;
    var acc: [2 * N]u32 = undefined;

    var seed: u32 = 0xCAFE_BABE;
    for (0..N) |i| {
        seed = seed *% 1664525 +% 1013904223;
        a[i] = (seed >> 16) & MASK;
        seed = seed *% 1664525 +% 1013904223;
        b[i] = (seed >> 16) & MASK;
    }
    for (0..2 * N) |i| acc[i] = 0;

    for (0..48) |iter| {
        karatsuba16(&a, &b, &prod);
        var carry: u32 = 0;
        for (0..2 * N) |i| {
            const s = acc[i] +% prod[i] +% carry;
            acc[i] = s & MASK;
            carry = s >> 15;
        }
        @memcpy(a[0..N], prod[0..N]);
        b[iter & (N - 1)] = (b[iter & (N - 1)] +% 313) & MASK;
    }

    var hash: u32 = 0x2161_1362;
    for (0..2 * N) |i| {
        hash = (hash *% 16777619) ^ acc[i];
    }
    return hash;
}
