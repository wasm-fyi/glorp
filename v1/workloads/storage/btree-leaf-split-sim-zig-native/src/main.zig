// Fixed-capacity B-tree leaf page insertion with sorted midpoint splits.

const MAX_KEYS = 16;
const HALF = MAX_KEYS / 2;
const MAX_LEAVES = 64;

const Leaf = struct {
    keys: [MAX_KEYS]u32,
    count: usize,
    next: usize,
};

export fn benchmark() u32 {
    var leaves: [MAX_LEAVES]Leaf = undefined;
    var num_leaves: usize = 1;
    leaves[0].count = 0;
    leaves[0].next = MAX_LEAVES;

    var seed: u32 = 0xB7EE_5917;
    var total_splits: u32 = 0;

    for (0..380) |i| {
        seed = seed *% 1664525 +% 1013904223;
        const key: u32 = if ((i & 3) == 0)
            @as(u32, @intCast(i * 17))
        else
            (seed >> 12) & 0xFFFF;

        // Locate target leaf by traversing linked leaves
        var cur: usize = 0;
        while (leaves[cur].next < MAX_LEAVES) {
            const nxt = leaves[cur].next;
            if (leaves[nxt].count > 0 and key >= leaves[nxt].keys[0]) {
                cur = nxt;
            } else {
                break;
            }
        }

        // Split if full
        if (leaves[cur].count == MAX_KEYS and num_leaves < MAX_LEAVES) {
            const nl = num_leaves;
            num_leaves += 1;
            @memcpy(leaves[nl].keys[0..HALF], leaves[cur].keys[HALF..MAX_KEYS]);
            leaves[nl].count = HALF;
            leaves[nl].next = leaves[cur].next;
            leaves[cur].count = HALF;
            leaves[cur].next = nl;
            total_splits +%= 1;
            if (key >= leaves[nl].keys[0]) cur = nl;
        }

        if (leaves[cur].count < MAX_KEYS) {
            var pos = leaves[cur].count;
            while (pos > 0 and leaves[cur].keys[pos - 1] > key) : (pos -= 1) {
                leaves[cur].keys[pos] = leaves[cur].keys[pos - 1];
            }
            leaves[cur].keys[pos] = key;
            leaves[cur].count += 1;
        }
    }

    var hash: u32 = total_splits *% 0x9E37_79B9;
    var cur: usize = 0;
    while (cur < MAX_LEAVES) {
        for (0..leaves[cur].count) |k| {
            hash = (hash *% 31) ^ leaves[cur].keys[k];
        }
        cur = leaves[cur].next;
    }
    return hash ^ @as(u32, @intCast(num_leaves));
}
