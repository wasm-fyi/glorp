const std = @import("std");
const rbtree = @import("rbtree.zig");
const query = @import("query.zig");

var g_heap_buf: [512 * 1024]u8 = undefined;

const IntervalRec = struct {
    low: i64,
    high: i64,
    id: u32,
    active: bool,
};

inline fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn bruteForceOverlap(recs: []const IntervalRec, q_low: i64, q_high: i64, out: []u32) usize {
    var cnt: usize = 0;
    for (recs) |r| {
        if (!r.active) continue;
        if (query.intervalsOverlap(r.low, r.high, q_low, q_high)) {
            if (cnt < out.len) {
                out[cnt] = r.id;
                cnt += 1;
            }
        }
    }
    return cnt;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;

    for (0..4) |pass| {
        fba.reset();
        var rng: u64 = 0x243F6A8885A308D3 ^ (@as(u64, pass + 1) *% 0x9e3779b97f4a7c15);

        const n_init: u32 = @intCast(360 + pass * 160);
        const n_extra: u32 = @intCast(120 + pass * 40);
        const total_cap = n_init + n_extra + 16;

        var tree = rbtree.IntervalTree.init(alloc, total_cap) catch return 0xDEAD_0001;
        const recs = alloc.alloc(IntervalRec, n_init + n_extra) catch return 0xDEAD_0002;
        const tree_hits = alloc.alloc(u32, total_cap) catch return 0xDEAD_0003;
        const ref_hits = alloc.alloc(u32, total_cap) catch return 0xDEAD_0004;
        const stack_buf = alloc.alloc(u32, 128) catch return 0xDEAD_0005;

        // 1. Insert initial intervals with shared low endpoints, narrow, wide, and point intervals
        for (0..n_init) |i| {
            const z1 = splitmix64(&rng);
            const z2 = splitmix64(&rng);
            const low: i64 = @as(i64, @intCast(z1 % 8000)) - 2000;
            const span: i64 = if ((i % 13) == 0) 0 else @as(i64, @intCast(1 + (z2 % 650)));
            const high: i64 = low + span;
            const id: u32 = @intCast(i + 1);
            recs[i] = .{ .low = low, .high = high, .id = id, .active = true };
            if (!tree.insert(low, high, id)) return 0xDEAD_0006;
        }

        const v1 = tree.verify();
        if (!v1.ok or v1.node_count != n_init) return 0xDEAD_0007;

        // 2. Delete ~35% of nodes in scrambled order to exercise all RB delete fixup cases
        var deleted: u32 = 0;
        for (0..n_init) |i| {
            if ((i * 7 + pass) % 3 == 0) {
                const r = &recs[i];
                if (!tree.deleteInterval(r.low, r.high, r.id)) return 0xDEAD_0008;
                r.active = false;
                deleted += 1;
            }
        }

        const v2 = tree.verify();
        if (!v2.ok or v2.node_count != n_init - deleted) return 0xDEAD_0009;

        // 3. Re-insert new batch (reusing freed node slots)
        for (0..n_extra) |j| {
            const idx = n_init + j;
            const z1 = splitmix64(&rng);
            const z2 = splitmix64(&rng);
            const low: i64 = @as(i64, @intCast(z1 % 8500)) - 2200;
            const span: i64 = @as(i64, @intCast((z2 % 900) + 5));
            const high: i64 = low + span;
            const id: u32 = @intCast(idx + 1);
            recs[idx] = .{ .low = low, .high = high, .id = id, .active = true };
            if (!tree.insert(low, high, id)) return 0xDEAD_000A;
        }

        const v3 = tree.verify();
        if (!v3.ok or v3.node_count != n_init - deleted + n_extra) return 0xDEAD_000B;

        // 4. Execute overlap queries & stabbing queries, verifying exact match with brute force
        var nodes_visited: u64 = 0;
        const active_slice = recs[0 .. n_init + n_extra];
        const num_queries: usize = 200;

        for (0..num_queries) |q| {
            const z1 = splitmix64(&rng);
            const z2 = splitmix64(&rng);
            const q_low: i64 = @as(i64, @intCast(z1 % 9000)) - 2500;
            const q_high: i64 = if ((q & 3) == 0) q_low else q_low + @as(i64, @intCast(z2 % 350));

            const cnt = if ((q & 3) == 0)
                query.stabbingAll(&tree, q_low, tree_hits, stack_buf, &nodes_visited)
            else
                query.overlapAll(&tree, q_low, q_high, tree_hits, stack_buf, &nodes_visited);

            const any_hit = query.overlapAny(&tree, q_low, q_high);
            if ((cnt == 0) != (any_hit == null)) return 0xDEAD_000C;

            // Cross-check exact result set on first 64 queries (and every 4th thereafter)
            if (q < 64 or (q & 3) == 0) {
                const ref_cnt = bruteForceOverlap(active_slice, q_low, q_high, ref_hits);
                if (cnt != ref_cnt) return 0xDEAD_000D;
                std.sort.pdq(u32, tree_hits[0..cnt], {}, comptime std.sort.asc(u32));
                std.sort.pdq(u32, ref_hits[0..ref_cnt], {}, comptime std.sort.asc(u32));
                if (!std.mem.eql(u32, tree_hits[0..cnt], ref_hits[0..ref_cnt])) {
                    return 0xDEAD_000E;
                }
            } else {
                std.sort.pdq(u32, tree_hits[0..cnt], {}, comptime std.sort.asc(u32));
            }

            h = fnv64(h, @intCast(cnt));
            for (tree_hits[0..cnt]) |id| {
                h = fnv64(h, id);
            }
        }

        h = fnv64(h, v3.black_height);
        h = fnv64(h, v3.node_count);
        h = fnv64(h, tree.rotations);
        h = fnv64(h, nodes_visited);
        h = fnv64(h, @bitCast(tree.nodes[tree.root].max_high));
    }

    return h;
}
