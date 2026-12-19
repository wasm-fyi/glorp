const std = @import("std");
const net = @import("network.zig");

pub const InstanceSpec = struct {
    name: []const u8,
    n: u32,
    source: u32,
    sink: u32,
    edges: []net.RawEdge,
};

fn addEdge(list: *std.ArrayListUnmanaged(net.RawEdge), alloc: std.mem.Allocator, u: u32, v: u32, cap: i64) !void {
    if (u == v or cap <= 0) return;
    try list.append(alloc, .{ .from = u, .to = v, .cap = cap });
}

/// 1. Dense random multi-tier bottleneck network (160 nodes, ~6,400 edges)
pub fn genDenseBottleneck(alloc: std.mem.Allocator) !InstanceSpec {
    var rng = std.Random.Xoshiro256.init(0x51A7_9001_C0DE_1001);
    const rand = rng.random();
    const n: u32 = 160;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    // Backbone + dense forward & cross edges with bottleneck middle cut
    for (0..n) |ui| {
        const u: u32 = @intCast(ui);
        if (u == t) continue;
        const deg: usize = if (u == s) 56 else 40;
        for (0..deg) |_| {
            var v = rand.intRangeLessThan(u32, 1, n);
            if (v == u) v = if (u + 1 < n) u + 1 else 1;
            const crosses_mid = (u < n / 2 and v >= n / 2);
            const cap: i64 = if (crosses_mid)
                @intCast(rand.intRangeAtMost(u32, 5, 45))
            else
                @intCast(rand.intRangeAtMost(u32, 40, 420));
            try addEdge(&list, alloc, u, v, cap);
        }
    }
    return .{ .name = "dense_bottleneck", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 2. Washington-style dense layered DAG with back-arcs and choke layers (182 nodes, ~4,800 edges)
pub fn genLayeredWashington(alloc: std.mem.Allocator) !InstanceSpec {
    var rng = std.Random.Xoshiro256.init(0x77AA_3141_5926_2002);
    const rand = rng.random();
    const layers: u32 = 10;
    const width: u32 = 18;
    const n: u32 = 2 + layers * width;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    // Source to layer 0
    for (0..width) |j| {
        const v: u32 = 1 + @as(u32, @intCast(j));
        try addEdge(&list, alloc, s, v, @intCast(rand.intRangeAtMost(u32, 200, 900)));
    }

    for (0..layers) |li| {
        const l: u32 = @intCast(li);
        for (0..width) |ji| {
            const j: u32 = @intCast(ji);
            const u = 1 + l * width + j;
            if (l + 1 < layers) {
                // Connect densely to next layer + skip layer
                const choke = (l == 4);
                for (0..width) |ki| {
                    const k: u32 = @intCast(ki);
                    if ((j + k + l) % 3 == 0 or (j == k)) {
                        const v = 1 + (l + 1) * width + k;
                        const cap: i64 = if (choke)
                            @intCast(rand.intRangeAtMost(u32, 12, 85))
                        else
                            @intCast(rand.intRangeAtMost(u32, 60, 500));
                        try addEdge(&list, alloc, u, v, cap);
                    }
                }
                // Skip connections to layer l+2
                if (l + 2 < layers) {
                    for (0..4) |_| {
                        const k = rand.intRangeLessThan(u32, 0, width);
                        const v = 1 + (l + 2) * width + k;
                        try addEdge(&list, alloc, u, v, @intCast(rand.intRangeAtMost(u32, 25, 180)));
                    }
                }
            } else {
                try addEdge(&list, alloc, u, t, @intCast(rand.intRangeAtMost(u32, 220, 880)));
            }
            // Intra-layer lateral mixing edges
            const lat = 1 + l * width + ((j + 1) % width);
            try addEdge(&list, alloc, u, lat, @intCast(rand.intRangeAtMost(u32, 30, 160)));
            // Occasional backward feedback edges
            if (l > 0 and (j + l) % 4 == 0) {
                const back = 1 + (l - 1) * width + ((j * 5 + 3) % width);
                try addEdge(&list, alloc, u, back, @intCast(rand.intRangeAtMost(u32, 15, 70)));
            }
        }
    }

    return .{ .name = "layered_washington", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 3. Dense bipartite assignment / capacitated transportation network (222 nodes, ~4,600 edges)
pub fn genBipartiteAssignment(alloc: std.mem.Allocator) !InstanceSpec {
    var rng = std.Random.Xoshiro256.init(0xB1BA_4242_CAFE_3003);
    const rand = rng.random();
    const left_n: u32 = 110;
    const right_n: u32 = 110;
    const n: u32 = 2 + left_n + right_n;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    for (0..left_n) |i| {
        const u: u32 = 1 + @as(u32, @intCast(i));
        try addEdge(&list, alloc, s, u, @intCast(rand.intRangeAtMost(u32, 40, 260)));
        // 38 dense edges per left vertex into right partition
        for (0..38) |k| {
            const r_idx = @as(u32, @intCast((i * 7 + k * 3 + rand.intRangeLessThan(usize, 0, 5)) % right_n));
            const v: u32 = 1 + left_n + r_idx;
            try addEdge(&list, alloc, u, v, @intCast(rand.intRangeAtMost(u32, 3, 28)));
        }
    }
    for (0..right_n) |j| {
        const v: u32 = 1 + left_n + @as(u32, @intCast(j));
        try addEdge(&list, alloc, v, t, @intCast(rand.intRangeAtMost(u32, 45, 250)));
    }
    return .{ .name = "bipartite_assignment", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 4. 20x20 8-connected image segmentation s-t min-cut grid (402 nodes, ~3,900 edges)
pub fn genGridSegmentation(alloc: std.mem.Allocator) !InstanceSpec {
    const w: u32 = 20;
    const h: u32 = 20;
    const n: u32 = 2 + w * h;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    // Synthetic grayscale image with two foreground blobs and textured background
    var lum: [w * h]i32 = undefined;
    for (0..h) |yi| {
        for (0..w) |xi| {
            const x: i32 = @intCast(xi);
            const y: i32 = @intCast(yi);
            const dx1 = x - 6;
            const dy1 = y - 7;
            const d1 = dx1 * dx1 + dy1 * dy1;
            const dx2 = x - 14;
            const dy2 = y - 13;
            const d2 = dx2 * dx2 + dy2 * dy2;
            const base: i32 = if (d1 <= 20 or d2 <= 25) 210 else 48;
            const ripple: i32 = @as(i32, @intCast(((xi * 37 + yi * 73) ^ (xi * yi)) % 41)) - 20;
            lum[yi * w + xi] = @max(0, @min(255, base + ripple));
        }
    }

    const dirs = [_][2]i32{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 }, .{ 1, 1 }, .{ -1, -1 }, .{ 1, -1 }, .{ -1, 1 } };
    for (0..h) |yi| {
        for (0..w) |xi| {
            const id: u32 = 1 + @as(u32, @intCast(yi * w + xi));
            const px = lum[yi * w + xi];
            // Data terms (foreground vs background likelihood)
            const fg_cap: i64 = @intCast(@max(1, px));
            const bg_cap: i64 = @intCast(@max(1, 255 - px));
            try addEdge(&list, alloc, s, id, fg_cap);
            try addEdge(&list, alloc, id, t, bg_cap);

            for (dirs, 0..) |d, di| {
                const nx = @as(i32, @intCast(xi)) + d[0];
                const ny = @as(i32, @intCast(yi)) + d[1];
                if (nx < 0 or ny < 0 or nx >= @as(i32, w) or ny >= @as(i32, h)) continue;
                const nid: u32 = 1 + @as(u32, @intCast(@as(usize, @intCast(ny)) * w + @as(usize, @intCast(nx))));
                const diff = @abs(px - lum[@as(usize, @intCast(ny)) * w + @as(usize, @intCast(nx))]);
                const base_smooth: i64 = if (di < 4) 120 else 75;
                const smooth = @max(@as(i64, 4), base_smooth - @divTrunc(@as(i64, @intCast(diff)) * 3, 5));
                try addEdge(&list, alloc, id, nid, smooth);
            }
        }
    }
    return .{ .name = "grid_segmentation", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 5. RMFGEN-style 3D frame flow network (5x5 grid x 9 frames = 225 nodes, ~2,100 edges)
pub fn genRmfgenFrames(alloc: std.mem.Allocator) !InstanceSpec {
    var rng = std.Random.Xoshiro256.init(0x524D_4647_454E_5005);
    const rand = rng.random();
    const side: u32 = 5;
    const frame_sz: u32 = side * side;
    const depth: u32 = 9;
    const n: u32 = frame_sz * depth;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    var perm: [frame_sz]u32 = undefined;
    for (0..depth) |f| {
        const f_base: u32 = @intCast(f * frame_sz);
        // Bidirectional intra-frame grid edges (high capacity)
        for (0..side) |y| {
            for (0..side) |x| {
                const u = f_base + @as(u32, @intCast(y * side + x));
                if (x + 1 < side) {
                    const v = u + 1;
                    const c: i64 = @intCast(rand.intRangeAtMost(u32, 300, 900));
                    try addEdge(&list, alloc, u, v, c);
                    try addEdge(&list, alloc, v, u, c);
                }
                if (y + 1 < side) {
                    const v = u + side;
                    const c: i64 = @intCast(rand.intRangeAtMost(u32, 300, 900));
                    try addEdge(&list, alloc, u, v, c);
                    try addEdge(&list, alloc, v, u, c);
                }
            }
        }
        // Inter-frame random permutation edges (lower capacity)
        if (f + 1 < depth) {
            const next_base: u32 = @intCast((f + 1) * frame_sz);
            for (0..frame_sz) |i| perm[i] = @intCast(i);
            rand.shuffle(u32, &perm);
            for (0..frame_sz) |i| {
                const u = f_base + @as(u32, @intCast(i));
                const v = next_base + perm[i];
                try addEdge(&list, alloc, u, v, @intCast(rand.intRangeAtMost(u32, 20, 140)));
                // Secondary diagonal cross-frame link
                const v2 = next_base + perm[(i + 7) % frame_sz];
                try addEdge(&list, alloc, u, v2, @intCast(rand.intRangeAtMost(u32, 10, 75)));
            }
        }
    }

    return .{ .name = "rmfgen_frames", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 6. Dense near-complete expander with harmonic capacity decay (120 nodes, ~7,140 edges)
pub fn genCompleteExpander(alloc: std.mem.Allocator) !InstanceSpec {
    const n: u32 = 120;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    for (0..n) |ui| {
        const u: u32 = @intCast(ui);
        for ((ui + 1)..n) |vi| {
            const v: u32 = @intCast(vi);
            const dist: u32 = v - u;
            const hash_val: u32 = ((u *% 2654435761) ^ (v *% 2246822519)) >> 24;
            const cap_fwd: i64 = @intCast(1 + (360 / (dist + 3)) + (hash_val % 19));
            try addEdge(&list, alloc, u, v, cap_fwd);
            if ((u + v) % 5 == 0 and u != s and v != t) {
                const cap_rev: i64 = @intCast(1 + (hash_val % 11));
                try addEdge(&list, alloc, v, u, cap_rev);
            }
        }
    }
    return .{ .name = "complete_expander", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}

/// 7. AK-style diamond-chain hard gadget that stresses gap relabeling and global BFS (186 nodes)
pub fn genAkHardGadget(alloc: std.mem.Allocator) !InstanceSpec {
    const k: u32 = 45;
    // Nodes: s=0, spine a[0..k], b[0..k], bypass c[0..k], side d[0..k], t=n-1
    const n: u32 = 2 + 4 * k;
    const s: u32 = 0;
    const t: u32 = n - 1;
    var list: std.ArrayListUnmanaged(net.RawEdge) = .empty;

    const big: i64 = 100_000;
    for (0..k) |ii| {
        const i: u32 = @intCast(ii);
        const a = 1 + i;
        const b = 1 + k + i;
        const c = 1 + 2 * k + i;
        const d = 1 + 3 * k + i;

        // Diamond gadget at stage i
        try addEdge(&list, alloc, a, b, 1 + @as(i64, @intCast((i * 13 + 7) % 31)));
        try addEdge(&list, alloc, a, c, 2 + @as(i64, @intCast((i * 17 + 3) % 23)));
        try addEdge(&list, alloc, b, d, 3 + @as(i64, @intCast((i * 11 + 5) % 29)));
        try addEdge(&list, alloc, c, d, 1 + @as(i64, @intCast((i * 19 + 1) % 19)));
        try addEdge(&list, alloc, b, c, 4);

        if (i + 1 < k) {
            const a_next = 1 + (i + 1);
            const b_next = 1 + k + (i + 1);
            const d_next = 1 + 3 * k + (i + 1);
            try addEdge(&list, alloc, a, a_next, big);
            try addEdge(&list, alloc, d, d_next, big);
            try addEdge(&list, alloc, d, b_next, 15 + @as(i64, @intCast(i % 9)));
        }
        // Long bypasses creating nested height gaps when saturated
        if (i + 3 < k) {
            try addEdge(&list, alloc, c, 1 + 2 * k + (i + 3), 9 + @as(i64, @intCast(i % 7)));
        }
    }
    // Wire source to first spine and midpoints, last spine to sink
    try addEdge(&list, alloc, s, 1, big);
    try addEdge(&list, alloc, s, 1 + k / 2, 120);
    try addEdge(&list, alloc, 1 + 3 * k + (k - 1), t, big);
    try addEdge(&list, alloc, 1 + 2 * k + (k - 1), t, 240);
    try addEdge(&list, alloc, 1 + (k - 1), t, 180);

    return .{ .name = "ak_hard_gadget", .n = n, .source = s, .sink = t, .edges = try list.toOwnedSlice(alloc) };
}
