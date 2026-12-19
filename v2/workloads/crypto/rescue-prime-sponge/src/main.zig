const std = @import("std");
const gf = @import("goldilocks.zig");
const rp = @import("rescue_prime.zig");

fn mix64(x_in: u64) u64 {
    var x = x_in +% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

/// Deterministic floating-point domain-quantizer using saturating float-to-int conversions.
fn quantizeWeights(seed: u64, out: *[16]u64) void {
    var f: f64 = @floatFromInt(seed & 0xFFFF_FFFF);
    for (0..16) |i| {
        f = @sin(f * 0.001234567 + @as(f64, @floatFromInt(i + 1))) * 1e9;
        const q_pos: u64 = @intFromFloat(@abs(f));
        const q_signed: i32 = @intFromFloat(f * 0.0001);
        out[i] = gf.add(q_pos % gf.P, gf.fromSignedDelta(@truncate(q_signed)));
    }
}

export fn benchmark() u64 {
    const engine = rp.RescuePrime.init();

    // 1. Algebraic S-box & full permutation invertibility verification.
    var st: [rp.WIDTH]u64 = undefined;
    var orig: [rp.WIDTH]u64 = undefined;
    for (0..rp.WIDTH) |i| {
        const v = mix64(@as(u64, 0x5245534355453031) +% i) % gf.P;
        if (gf.sboxAlphaInv(gf.sboxAlpha(v)) != v) return 0xdead0001;
        if (gf.sboxAlpha(gf.sboxAlphaInv(v)) != v) return 0xdead0002;
        st[i] = v;
        orig[i] = v;
    }
    engine.permute(&st);
    var roundtrip = st;
    engine.invertPermute(&roundtrip);
    if (!std.mem.eql(u64, &orig, &roundtrip)) return 0xdead0003;

    // 2. Hash multiple message lengths via Rescue-Prime sponge.
    var msg: [48]u64 = undefined;
    var weights: [16]u64 = undefined;
    quantizeWeights(0x1337cafe, &weights);
    for (0..48) |i| {
        msg[i] = gf.add(mix64(@as(u64, i) *% 0x9e3779b97f4a7c15) % gf.P, weights[i & 15]);
    }

    var checksum: u64 = 0x94d049bb133111eb;
    const lengths = [_]usize{ 1, 7, 8, 9, 16, 23, 32, 48 };
    for (lengths) |len| {
        const digest = engine.hashElements(msg[0..len]);
        for (digest) |d| checksum = mix64(checksum ^ d);
    }

    // 3. Build a 32-leaf (128-element) Rescue-Prime Merkle tree and verify inclusion roots.
    var leaves: [32][rp.CAPACITY]u64 = undefined;
    for (0..32) |leaf_idx| {
        var leaf_input: [6]u64 = undefined;
        for (0..6) |k| {
            leaf_input[k] = mix64((@as(u64, leaf_idx) << 8) ^ k) % gf.P;
        }
        leaves[leaf_idx] = engine.hashElements(&leaf_input);
    }

    var level: [32][rp.CAPACITY]u64 = leaves;
    var count: usize = 32;
    while (count > 1) {
        const half = count / 2;
        for (0..half) |i| {
            var pair: [2 * rp.CAPACITY]u64 = undefined;
            @memcpy(pair[0..rp.CAPACITY], &level[2 * i]);
            @memcpy(pair[rp.CAPACITY .. 2 * rp.CAPACITY], &level[2 * i + 1]);
            level[i] = engine.hashElements(&pair);
        }
        count = half;
    }

    for (level[0]) |r| {
        checksum = mix64(checksum ^ r);
    }

    // 4. Chain 64 sponge permutations for sustained throughput.
    var chain = st;
    for (0..64) |iter| {
        chain[0] = gf.add(chain[0], @as(u64, iter));
        engine.permute(&chain);
    }
    for (chain) |c| checksum = mix64(checksum ^ c);

    return checksum;
}
