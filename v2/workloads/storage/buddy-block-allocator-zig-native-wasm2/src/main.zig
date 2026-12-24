// Binary buddy-tree block allocator with power-of-two splits and neighbor coalescing.

const MAX_ORDER = 6; // 64 leaf blocks; tree has 127 nodes (indices 1..127)
const TREE_NODES = 128;

// Node state: 0 = free, 1 = split, 2 = allocated
fn buddyAlloc(tree: *[TREE_NODES]u8, target_level: usize) usize {
    const start: usize = @as(usize, 1) << @as(u5, @intCast(target_level));
    const end: usize = start << 1;
    var node = start;
    while (node < end) : (node += 1) {
        if (tree[node] != 0) continue;
        // Check no ancestor is allocated
        var anc = node >> 1;
        var blocked = false;
        while (anc >= 1) : (anc >>= 1) {
            if (tree[anc] == 2) {
                blocked = true;
                break;
            }
        }
        if (blocked) continue;
        tree[node] = 2;
        anc = node >> 1;
        while (anc >= 1) : (anc >>= 1) {
            if (tree[anc] == 0) tree[anc] = 1;
        }
        return node;
    }
    return 0;
}

fn buddyFree(tree: *[TREE_NODES]u8, node_in: usize) u32 {
    if (node_in == 0 or tree[node_in] != 2) return 0;
    var node = node_in;
    tree[node] = 0;
    var coalesces: u32 = 0;
    while (node > 1) {
        const buddy = node ^ 1;
        const parent = node >> 1;
        if (tree[buddy] == 0) {
            tree[parent] = 0;
            node = parent;
            coalesces +%= 1;
        } else {
            break;
        }
    }
    return coalesces;
}

export fn benchmark() u32 {
    var tree: [TREE_NODES]u8 = undefined;
    var snap: [TREE_NODES]u8 = undefined;
    var live: [32]usize = undefined;

    for (0..TREE_NODES) |i| tree[i] = 0;
    for (0..32) |i| live[i] = 0;

    var seed: u32 = 0xB0DD_7A11;
    var allocs: u32 = 0;
    var coalesces: u32 = 0;

    for (0..400) |_| {
        seed = seed *% 1664525 +% 1013904223;
        const slot = (seed >> 16) & 31;
        if (live[slot] == 0) {
            const level: usize = 2 + ((seed >> 22) & 3); // orders 2..5
            const n = buddyAlloc(&tree, level);
            if (n != 0) {
                live[slot] = n;
                allocs +%= 1;
            }
        } else {
            coalesces +%= buddyFree(&tree, live[slot]);
            live[slot] = 0;
        }
    }

    @memcpy(snap[0..TREE_NODES], tree[0..TREE_NODES]);
    var hash: u32 = (allocs << 16) ^ coalesces;
    for (1..TREE_NODES) |i| {
        hash = (hash *% 31) ^ snap[i];
    }
    return hash;
}
