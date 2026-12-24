// Canonical Huffman bit-length table and prefix code builder from synthetic frequency histograms.

export fn benchmark() u32 {
    const n_sym: usize = 32;
    const max_nodes: usize = 2 * n_sym;

    var freqs: [n_sym]u32 = undefined;
    var freqs_work: [n_sym]u32 = undefined;
    var weight: [max_nodes]u32 = @splat(0);
    var parent: [max_nodes]u8 = @splat(255);
    var active: [max_nodes]bool = @splat(false);

    var rng: u32 = 0xA5A5_5A5A;
    for (0..n_sym) |i| {
        rng = rng *% 1664525 +% 1013904223;
        // Zipf-like skewed frequencies
        const base: u32 = @intCast(512 / (i + 1));
        freqs[i] = base +% ((rng >> 20) & 63) +% 1;
    }

    @memcpy(&freqs_work, &freqs);

    for (0..n_sym) |i| {
        weight[i] = freqs_work[i];
        active[i] = true;
    }

    // Build Huffman tree by repeatedly merging two minimum-weight active nodes
    var next_node: usize = n_sym;
    for (0..n_sym - 1) |_| {
        var m1: usize = max_nodes;
        var m2: usize = max_nodes;
        for (0..next_node) |k| {
            if (!active[k]) continue;
            if (m1 == max_nodes or weight[k] < weight[m1]) {
                m2 = m1;
                m1 = k;
            } else if (m2 == max_nodes or weight[k] < weight[m2]) {
                m2 = k;
            }
        }
        active[m1] = false;
        active[m2] = false;
        parent[m1] = @intCast(next_node);
        parent[m2] = @intCast(next_node);
        weight[next_node] = weight[m1] +% weight[m2];
        active[next_node] = true;
        next_node += 1;
    }

    // Compute bit lengths by walking up parent pointers
    var lengths: [n_sym]u8 = undefined;
    var bl_count: [32]u32 = @splat(0);
    for (0..n_sym) |i| {
        var len: u8 = 0;
        var cur: usize = i;
        while (parent[cur] != 255) {
            cur = parent[cur];
            len += 1;
        }
        lengths[i] = len;
        bl_count[len] += 1;
    }

    // Assign canonical Huffman prefix codes
    var next_code: [32]u32 = @splat(0);
    var code: u32 = 0;
    for (1..32) |bits| {
        code = (code +% bl_count[bits - 1]) << 1;
        next_code[bits] = code;
    }

    var total_bits: u32 = 0;
    var digest: u32 = 0x811C_9DC5;
    for (0..n_sym) |i| {
        const l = lengths[i];
        const c = next_code[l];
        next_code[l] +%= 1;
        total_bits +%= freqs_work[i] *% @as(u32, l);
        digest ^= (c << 8) +% @as(u32, l);
        digest *%= 0x0100_0193;
    }
    return digest ^ total_bits;
}
