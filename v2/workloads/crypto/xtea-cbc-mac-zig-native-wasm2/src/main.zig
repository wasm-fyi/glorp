// 32-round XTEA Feistel block encryption and authentication in CBC-MAC mode.

fn xteaEncrypt(v0_in: u32, v1_in: u32, key: [4]u32) [2]u32 {
    var v0 = v0_in;
    var v1 = v1_in;
    var sum: u32 = 0;
    const delta: u32 = 0x9E37_79B9;

    for (0..32) |_| {
        v0 +%= (((v1 << 4) ^ (v1 >> 5)) +% v1) ^ (sum +% key[sum & 3]);
        sum +%= delta;
        v1 +%= (((v0 << 4) ^ (v0 >> 5)) +% v0) ^ (sum +% key[(sum >> 11) & 3]);
    }
    return .{ v0, v1 };
}

export fn benchmark() u32 {
    const n_blocks: usize = 128;
    var plain: [n_blocks * 2]u32 = undefined;
    var work: [n_blocks * 2]u32 = undefined;

    var rng: u32 = 0x2468_ACE0;
    for (0..n_blocks * 2) |i| {
        rng = rng *% 1664525 +% 1013904223;
        plain[i] = rng;
    }

    @memcpy(&work, &plain);

    const key = [4]u32{ 0xA56B_ABCD, 0x0000_0001, 0xFFFF_FFFF, 0xDEF0_1234 };
    var c0: u32 = 0x1122_3344;
    var c1: u32 = 0x5566_7788;
    var mac0: u32 = 0;
    var mac1: u32 = 0;

    for (0..n_blocks) |b| {
        const p0 = work[b * 2];
        const p1 = work[b * 2 + 1];

        // CBC encryption
        const enc = xteaEncrypt(p0 ^ c0, p1 ^ c1, key);
        c0 = enc[0];
        c1 = enc[1];
        work[b * 2] = c0;
        work[b * 2 + 1] = c1;

        // CBC-MAC over ciphertext
        const m = xteaEncrypt(c0 ^ mac0, c1 ^ mac1, key);
        mac0 = m[0];
        mac1 = m[1];
    }

    var hash: u32 = mac0 ^ (mac1 *% 0x0100_0193);
    for (0..n_blocks) |b| {
        hash ^= work[b * 2] +% work[b * 2 + 1];
        hash = (hash << 7) | (hash >> 25);
    }
    return hash;
}
