// Bounded min-heap maintaining top-K revenue groups while streaming synthetic order records.

const Entry = struct {
    group: u32,
    revenue: u32,
};

fn siftDown(heap: []Entry, start: usize) void {
    var i = start;
    while (true) {
        const left = i * 2 + 1;
        const right = left + 1;
        var smallest = i;
        if (left < heap.len and heap[left].revenue < heap[smallest].revenue) smallest = left;
        if (right < heap.len and heap[right].revenue < heap[smallest].revenue) smallest = right;
        if (smallest == i) break;
        const tmp = heap[i];
        heap[i] = heap[smallest];
        heap[smallest] = tmp;
        i = smallest;
    }
}

export fn benchmark() u32 {
    const n_groups: usize = 128;
    const n_orders: usize = 1024;
    const top_k: usize = 16;

    var rev: [n_groups]u32 = @splat(0);
    var rev_snap: [n_groups]u32 = undefined;

    // Stream synthetic order records and aggregate revenue per group
    var rng: u32 = 0x3366_99CC;
    for (0..n_orders) |_| {
        rng = rng *% 1664525 +% 1013904223;
        // Skewed group distribution
        const g1 = (rng >> 20) & (n_groups - 1);
        const g2 = (rng >> 12) & (n_groups - 1);
        const grp = if (g1 < g2) g1 else g2;
        const amount: u32 = ((rng >> 4) & 255) + 10;
        rev[grp] +%= amount;
    }

    @memcpy(&rev_snap, &rev);

    // Maintain bounded min-heap of top-K revenue groups
    var heap: [top_k]Entry = undefined;
    for (0..top_k) |i| {
        heap[i] = .{ .group = @intCast(i), .revenue = rev_snap[i] };
    }
    var idx: usize = top_k / 2;
    while (idx > 0) {
        idx -= 1;
        siftDown(&heap, idx);
    }

    for (top_k..n_groups) |g| {
        if (rev_snap[g] > heap[0].revenue) {
            heap[0] = .{ .group = @intCast(g), .revenue = rev_snap[g] };
            siftDown(&heap, 0);
        }
    }

    // Pop in ascending order to produce deterministic ordered top-K digest
    var hash: u32 = 0x811C_9DC5;
    var rem: usize = top_k;
    while (rem > 0) {
        const min_e = heap[0];
        hash ^= (min_e.group << 16) ^ min_e.revenue;
        hash *%= 0x0100_0193;
        rem -= 1;
        heap[0] = heap[rem];
        if (rem > 0) siftDown(heap[0..rem], 0);
    }
    return hash;
}
