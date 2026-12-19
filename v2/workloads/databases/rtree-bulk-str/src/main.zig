const std = @import("std");
const geom = @import("geom.zig");
const str = @import("str_tree.zig");

var g_arena_buf: [4 * 1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUnit(rng: *u64) f32 {
    const u = splitmix64(rng) >> 40; // 24-bit mantissa
    return @as(f32, @floatFromInt(u)) / 16777216.0;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    const num_items: usize = 4096;
    const items = try allocator.alloc(str.Item, num_items);
    var rng: u64 = 0x243f6a8885a308d3;

    // Generate clustered spatial rectangles (urban parcels + roads + uniform scatter)
    for (0..num_items) |i| {
        const cluster = i & 15;
        const cx = @as(f32, @floatFromInt(cluster & 3)) * 250.0 + 100.0;
        const cy = @as(f32, @floatFromInt(cluster >> 2)) * 250.0 + 100.0;
        const x0 = cx + (randUnit(&rng) - 0.5) * 180.0;
        const y0 = cy + (randUnit(&rng) - 0.5) * 180.0;
        const w = 2.0 + randUnit(&rng) * 28.0;
        const h = 2.0 + randUnit(&rng) * 28.0;
        items[i] = .{
            .mbr = geom.Rect.init(x0, y0, x0 + w, y0 + h),
            .id = @intCast(i + 1),
        };
    }

    const tree = try str.StrRTree.build(allocator, items);

    var hasher = std.hash.Wyhash.init(0xcbf29ce484222325);
    var scratch: [32]u8 = undefined;

    std.mem.writeInt(u32, scratch[0..4], @intCast(tree.slab.pages.items.len), .little);
    std.mem.writeInt(u16, scratch[4..6], tree.height, .little);
    std.mem.writeInt(u32, scratch[6..10], tree.root_id, .little);
    hasher.update(scratch[0..10]);

    // 1. Window intersection queries + brute-force oracle verification on first 16 queries
    var hits_buf: std.ArrayListUnmanaged(u32) = .empty;
    for (0..64) |q| {
        hits_buf.clearRetainingCapacity();
        const qx = randUnit(&rng) * 900.0;
        const qy = randUnit(&rng) * 900.0;
        const qw = 40.0 + randUnit(&rng) * 120.0;
        const qh = 40.0 + randUnit(&rng) * 120.0;
        const win = geom.Rect.init(qx, qy, qx + qw, qy + qh);

        const st = try tree.queryWindow(win, &hits_buf, allocator);
        if (q < 16) {
            var ref_hits: u32 = 0;
            var ref_xor: u64 = 0;
            for (items) |it| {
                if (it.mbr.intersects(win)) {
                    ref_hits += 1;
                    ref_xor ^= @as(u64, it.id) *% 0x9e3779b97f4a7c15;
                }
            }
            if (st.hits != ref_hits or st.id_xor != ref_xor) return 0xDEAD0001;
        }

        std.mem.writeInt(u32, scratch[0..4], st.hits, .little);
        std.mem.writeInt(u32, scratch[4..8], st.pages_visited, .little);
        std.mem.writeInt(u64, scratch[8..16], st.id_xor, .little);
        hasher.update(scratch[0..16]);
    }

    // 2. Best-first k-NN queries (k = 8) + brute-force k-NN oracle check on first 8
    const K: usize = 8;
    var knn_ids: [K]u32 = undefined;
    var knn_dists: [K]f32 = undefined;

    for (0..16) |q| {
        const px = randUnit(&rng) * 1000.0;
        const py = randUnit(&rng) * 1000.0;
        const got_k = try tree.queryKnn(allocator, px, py, K, &knn_ids, &knn_dists);
        if (got_k != K) return 0xDEAD0002;

        if (q < 8) {
            // Find exact K-th smallest distance via linear scan
            var ref_dists = try allocator.alloc(f32, num_items);
            for (items, 0..) |it, idx| {
                ref_dists[idx] = it.mbr.minDistSq(px, py);
            }
            std.sort.pdq(f32, ref_dists, {}, struct {
                fn lt(_: void, a: f32, b: f32) bool {
                    return a < b;
                }
            }.lt);
            for (0..K) |k_idx| {
                if (@abs(knn_dists[k_idx] - ref_dists[k_idx]) > 1e-4) return 0xDEAD0003;
            }
        }

        for (0..K) |k_idx| {
            std.mem.writeInt(u32, scratch[0..4], knn_ids[k_idx], .little);
            std.mem.writeInt(u32, scratch[4..8], @bitCast(knn_dists[k_idx]), .little);
            hasher.update(scratch[0..8]);
        }
    }

    return hasher.final();
}

export fn benchmark() callconv(.c) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEADFFFF;
}
