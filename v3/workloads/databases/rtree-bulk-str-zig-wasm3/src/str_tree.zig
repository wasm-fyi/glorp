const std = @import("std");
const geom = @import("geom.zig");
const slab = @import("slab.zig");

pub const Item = struct {
    mbr: geom.Rect,
    id: u32,
};

fn lessByCenterX(_: void, a: Item, b: Item) bool {
    const ax = a.mbr.centerX();
    const bx = b.mbr.centerX();
    if (ax != bx) return ax < bx;
    return a.id < b.id;
}

fn lessByCenterY(_: void, a: Item, b: Item) bool {
    const ay = a.mbr.centerY();
    const by = b.mbr.centerY();
    if (ay != by) return ay < by;
    return a.id < b.id;
}

pub const QueryStats = struct {
    hits: u32,
    pages_visited: u32,
    id_xor: u64,
};

const KnnEntry = struct {
    dist_sq: f32,
    id: u32,
    is_page: bool,
};

fn knnCompare(_: void, a: KnnEntry, b: KnnEntry) std.math.Order {
    if (a.dist_sq < b.dist_sq) return .lt;
    if (a.dist_sq > b.dist_sq) return .gt;
    if (a.id < b.id) return .lt;
    if (a.id > b.id) return .gt;
    return .eq;
}

pub const StrRTree = struct {
    slab: slab.PageSlab,
    root_id: u32,
    height: u16,
    item_count: usize,

    pub fn build(allocator: std.mem.Allocator, items_in: []const Item) !StrRTree {
        const work = try allocator.alloc(Item, items_in.len);
        @memcpy(work, items_in);

        const est_pages = (items_in.len / slab.PAGE_FANOUT) * 2 + 32;
        var page_slab = try slab.PageSlab.init(allocator, est_pages);

        var cur_slice = work;
        var next_items = try allocator.alloc(Item, (items_in.len + slab.PAGE_FANOUT - 1) / slab.PAGE_FANOUT + 1);
        var level: u16 = 0;

        while (true) {
            const n = cur_slice.len;
            const p_count = (n + slab.PAGE_FANOUT - 1) / slab.PAGE_FANOUT;
            const s_float = std.math.ceil(@sqrt(@as(f64, @floatFromInt(p_count))));
            const num_slices: usize = @max(1, @as(usize, @intFromFloat(s_float)));
            const slice_cap: usize = num_slices * slab.PAGE_FANOUT;

            // Step 1: Sort current items by X-center
            std.sort.pdq(Item, cur_slice, {}, lessByCenterX);

            var out_pages: usize = 0;
            var offset: usize = 0;
            while (offset < n) {
                const slice_end = @min(n, offset + slice_cap);
                const v_slice = cur_slice[offset..slice_end];

                // Step 2: Sort each vertical slice by Y-center
                std.sort.pdq(Item, v_slice, {}, lessByCenterY);

                // Step 3: Pack consecutive runs of up to PAGE_FANOUT items into slab pages
                var j: usize = 0;
                while (j < v_slice.len) {
                    const pack_end = @min(v_slice.len, j + slab.PAGE_FANOUT);
                    const pid = try page_slab.allocPage(level);
                    const page = &page_slab.pages.items[pid];
                    var page_mbr = geom.Rect.empty();
                    const cnt = pack_end - j;
                    for (0..cnt) |k| {
                        const it = v_slice[j + k];
                        page.child_mbrs[k] = it.mbr;
                        page.child_ids[k] = it.id;
                        page_mbr = page_mbr.unionBox(it.mbr);
                    }
                    page.count = @intCast(cnt);
                    page.mbr = page_mbr;

                    next_items[out_pages] = .{ .mbr = page_mbr, .id = pid };
                    out_pages += 1;
                    j = pack_end;
                }
                offset = slice_end;
            }

            if (out_pages == 1) {
                return .{
                    .slab = page_slab,
                    .root_id = next_items[0].id,
                    .height = level + 1,
                    .item_count = items_in.len,
                };
            }
            @memcpy(cur_slice[0..out_pages], next_items[0..out_pages]);
            cur_slice = cur_slice[0..out_pages];
            level += 1;
        }
    }

    pub fn queryWindow(self: *const StrRTree, win: geom.Rect, out_ids: *std.ArrayListUnmanaged(u32), allocator: std.mem.Allocator) !QueryStats {
        var stack: std.ArrayListUnmanaged(u32) = .empty;
        try stack.append(allocator, self.root_id);

        var stats = QueryStats{ .hits = 0, .pages_visited = 0, .id_xor = 0 };
        while (stack.items.len > 0) {
            const pid = stack.pop().?;
            const page = &self.slab.pages.items[pid];
            stats.pages_visited += 1;

            if (!page.mbr.intersects(win)) continue;

            const cnt: usize = page.count;
            if (page.level == 0) {
                for (0..cnt) |i| {
                    if (page.child_mbrs[i].intersects(win)) {
                        const id = page.child_ids[i];
                        try out_ids.append(allocator, id);
                        stats.hits += 1;
                        stats.id_xor ^= @as(u64, id) *% 0x9e3779b97f4a7c15;
                    }
                }
            } else {
                for (0..cnt) |i| {
                    if (page.child_mbrs[i].intersects(win)) {
                        try stack.append(allocator, page.child_ids[i]);
                    }
                }
            }
        }
        return stats;
    }

    pub fn queryKnn(self: *const StrRTree, allocator: std.mem.Allocator, qx: f32, qy: f32, k: usize, out_ids: []u32, out_dists: []f32) !usize {
        var pq = std.PriorityQueue(KnnEntry, void, knnCompare).initContext({});
        defer pq.deinit(allocator);

        const root_page = &self.slab.pages.items[self.root_id];
        try pq.push(allocator, .{
            .dist_sq = root_page.mbr.minDistSq(qx, qy),
            .id = self.root_id,
            .is_page = true,
        });

        var found: usize = 0;
        while (pq.items.len > 0 and found < k) {
            const top = pq.pop().?;
            if (!top.is_page) {
                out_ids[found] = top.id;
                out_dists[found] = top.dist_sq;
                found += 1;
                continue;
            }
            const page = &self.slab.pages.items[top.id];
            const cnt: usize = page.count;
            const child_is_page = page.level > 0;
            for (0..cnt) |i| {
                const d2 = page.child_mbrs[i].minDistSq(qx, qy);
                try pq.push(allocator, .{
                    .dist_sq = d2,
                    .id = page.child_ids[i],
                    .is_page = child_is_page,
                });
            }
        }
        return found;
    }
};
