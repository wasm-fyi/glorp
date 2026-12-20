const bptree = @import("bptree.zig");

const NUM_KEYS: usize = 5000;

var tree: bptree.BPlusTree = undefined;
var key_log: [NUM_KEYS]u64 = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

export fn benchmark() u64 {
    tree.reset();

    var rng: u64 = 0x243F_6A88_85A3_08D3;
    var checksum: u64 = 0xcbf29ce484222325;

    // 1. Bulk insert 5,000 64-bit keys across the full 64-bit keyspace
    for (0..NUM_KEYS) |i| {
        const k = splitmix64(&rng);
        const v = (k ^ 0xA5A5_5A5A_1234_5678) +% @as(u64, @intCast(i));
        key_log[i] = k;
        tree.insert(k, v);
    }

    // 2. In-place updates on every 4th key
    var idx: usize = 0;
    while (idx < NUM_KEYS) : (idx += 4) {
        const k = key_log[idx];
        tree.insert(k, (k *% 3) ^ 0xF00D_CAFE_BEEF_1337);
    }

    // 3. Point lookups (existing + missing keys)
    var hits: u64 = 0;
    var misses: u64 = 0;
    for (0..NUM_KEYS) |i| {
        if (tree.get(key_log[i])) |v| {
            hits += 1;
            checksum = fnvMix(checksum, v);
        } else {
            misses += 1;
        }
        const probe = splitmix64(&rng);
        if (tree.get(probe)) |v| {
            hits += 1;
            checksum = fnvMix(checksum, v);
        } else {
            misses += 1;
        }
    }
    checksum = fnvMix(checksum, hits);
    checksum = fnvMix(checksum, misses);

    // 4. 64 range scans across 64-bit slices
    for (0..64) |s| {
        const base = @as(u64, @intCast(s)) << 58;
        const span: u64 = (1 << 58) - 1;
        const lo = base +% (splitmix64(&rng) >> 6);
        const hi = base +% span;
        const rs = tree.rangeScan(lo, hi);
        checksum = fnvMix(checksum, rs.count);
        checksum = fnvMix(checksum, rs.hash);
    }

    // 5. Delete 3,200 keys (triggers borrows, merges, and tree height shrinkage)
    var deleted_count: u64 = 0;
    for (0..3200) |i| {
        const pick = (i * 37 + 13) % NUM_KEYS;
        if (tree.delete(key_log[pick])) {
            deleted_count += 1;
        }
    }
    checksum = fnvMix(checksum, deleted_count);
    checksum = fnvMix(checksum, tree.verifyAndHashAll());

    // 6. Re-insert 1,200 fresh keys (reusing freed node slots)
    for (0..1200) |i| {
        const k = splitmix64(&rng);
        const v = (k >> 13) ^ (@as(u64, @intCast(i)) *% 0x9e3779b97f4a7c15);
        tree.insert(k, v);
    }

    // 7. Final range scans + full structural invariant check and leaf-chain hash
    for (0..32) |s| {
        const lo = @as(u64, @intCast(s)) << 59;
        const hi = lo +% (1 << 58);
        const rs = tree.rangeScan(lo, hi);
        checksum = fnvMix(checksum, rs.count);
        checksum = fnvMix(checksum, rs.hash);
    }

    checksum = fnvMix(checksum, tree.verifyAndHashAll());
    // Also mix in 64-bit pointer address width sanity (always 8 bytes under memory64)
    checksum = fnvMix(checksum, @sizeOf(usize));
    return checksum;
}
