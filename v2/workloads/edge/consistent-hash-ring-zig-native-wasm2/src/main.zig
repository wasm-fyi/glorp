const NODES: usize = 16;
const VNODES_PER_NODE: usize = 16;
const RING_LEN: usize = NODES * VNODES_PER_NODE;

var ring_hashes: [RING_LEN]u32 = undefined;
var ring_nodes: [RING_LEN]u8 = undefined;
var tmp_hashes: [RING_LEN]u32 = undefined;
var tmp_nodes: [RING_LEN]u8 = undefined;
var node_hits: [NODES]u32 = undefined;

fn mix32(x: u32) u32 {
    var v = x;
    v ^= v >> 16;
    v *%= 0x7feb352d;
    v ^= v >> 15;
    v *%= 0x846ca68b;
    v ^= v >> 16;
    return v;
}

export fn benchmark() u32 {
    for (0..NODES) |n| {
        node_hits[n] = 0;
        for (0..VNODES_PER_NODE) |v| {
            const idx = n * VNODES_PER_NODE + v;
            const key = (@as(u32, @intCast(n)) *% 2654435761) ^ (@as(u32, @intCast(v)) *% 40503);
            tmp_hashes[idx] = mix32(key +% 0x9e3779b9);
            tmp_nodes[idx] = @intCast(n);
        }
    }

    @memcpy(ring_hashes[0..RING_LEN], tmp_hashes[0..RING_LEN]);
    @memcpy(ring_nodes[0..RING_LEN], tmp_nodes[0..RING_LEN]);

    // Insertion sort the virtual-node hash ring by hash value.
    for (1..RING_LEN) |i| {
        const kh = ring_hashes[i];
        const kn = ring_nodes[i];
        var j: usize = i;
        while (j > 0 and ring_hashes[j - 1] > kh) : (j -= 1) {
            ring_hashes[j] = ring_hashes[j - 1];
            ring_nodes[j] = ring_nodes[j - 1];
        }
        ring_hashes[j] = kh;
        ring_nodes[j] = kn;
    }

    // Route 4096 synthetic request keys via binary search on the ring.
    var seed: u32 = 0x13579bdf;
    var acc: u32 = 0;
    for (0..4096) |r| {
        seed = mix32(seed +% @as(u32, @intCast(r)) *% 0x45d9f3b);
        var lo: usize = 0;
        var hi: usize = RING_LEN;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (ring_hashes[mid] < seed) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        const pos = if (lo == RING_LEN) 0 else lo;
        const owner = ring_nodes[pos];
        node_hits[owner] +%= 1;
        acc = (acc *% 33) ^ (@as(u32, owner) +% (ring_hashes[pos] >> 24));
    }

    var checksum: u32 = acc;
    for (0..NODES) |n| {
        checksum = (checksum *% 16777619) ^ node_hits[n];
    }
    return checksum;
}
