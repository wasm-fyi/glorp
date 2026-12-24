// Reverse postorder (RPO) numbering and natural back-edge detection on synthetic directed CFGs.

export fn benchmark() u32 {
    const n: usize = 64;
    var succ0: [n]u8 = undefined;
    var succ1: [n]u8 = undefined;
    var succ0_copy: [n]u8 = undefined;

    var rng: u32 = 0xDEAD_C0DE;
    for (0..n) |i| {
        rng = rng *% 1664525 +% 1013904223;
        if (i + 1 < n) {
            succ0[i] = @intCast(i + 1);
            const r = (rng >> 20) & 7;
            if (r == 0 and i >= 4) {
                succ1[i] = @intCast(i - 4); // loop back-edge
            } else if (r == 1 and i >= 8) {
                succ1[i] = @intCast(i - 7); // deeper back-edge
            } else if (i + 3 < n) {
                succ1[i] = @intCast(i + 3);
            } else {
                succ1[i] = @intCast(n - 1);
            }
        } else {
            succ0[i] = 255;
            succ1[i] = 255;
        }
    }

    @memcpy(&succ0_copy, &succ0);

    // Iterative DFS to compute postorder and RPO
    var visited: [n]bool = @splat(false);
    var on_stack: [n]bool = @splat(false);
    var stack_node: [n]u8 = undefined;
    var stack_edge: [n]u8 = undefined;
    var postorder: [n]u8 = @splat(0);
    var rpo_num: [n]u8 = @splat(255);

    var sp: usize = 0;
    var po_idx: usize = 0;
    var back_edges: u32 = 0;

    visited[0] = true;
    on_stack[0] = true;
    stack_node[0] = 0;
    stack_edge[0] = 0;
    sp = 1;

    while (sp > 0) {
        const u = stack_node[sp - 1];
        const e = stack_edge[sp - 1];
        if (e < 2) {
            stack_edge[sp - 1] = e + 1;
            const v = if (e == 0) succ0_copy[u] else succ1[u];
            if (v < n) {
                if (!visited[v]) {
                    visited[v] = true;
                    on_stack[v] = true;
                    stack_node[sp] = v;
                    stack_edge[sp] = 0;
                    sp += 1;
                } else if (on_stack[v]) {
                    back_edges +%= 1;
                }
            }
        } else {
            on_stack[u] = false;
            postorder[po_idx] = u;
            po_idx += 1;
            sp -= 1;
        }
    }

    for (0..po_idx) |i| {
        const node = postorder[po_idx - 1 - i];
        rpo_num[node] = @intCast(i);
    }

    var digest: u32 = back_edges *% 0x9E37_79B9;
    for (0..n) |i| {
        digest ^= (@as(u32, rpo_num[i]) << 8) +% @as(u32, postorder[i]);
        digest *%= 0x0100_0193;
    }
    return digest;
}
