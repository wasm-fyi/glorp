const std = @import("std");
const metric = @import("metric.zig");
const pager = @import("pager.zig");

const NODE_CAP = pager.NODE_CAP;
const INVALID_PAGE = pager.INVALID_PAGE;

pub const KnnItem = struct {
    obj_id: u32,
    dist: f32,

    pub fn maxOrder(_: void, a: KnnItem, b: KnnItem) std.math.Order {
        if (a.dist > b.dist) return .lt;
        if (a.dist < b.dist) return .gt;
        return std.math.order(b.obj_id, a.obj_id);
    }

    pub fn ascOrder(_: void, a: KnnItem, b: KnnItem) bool {
        if (a.dist != b.dist) return a.dist < b.dist;
        return a.obj_id < b.obj_id;
    }
};

const BranchItem = struct {
    page_id: u32,
    d_min: f32,
    d_parent: f32,

    pub fn minOrder(_: void, a: BranchItem, b: BranchItem) std.math.Order {
        if (a.d_min < b.d_min) return .lt;
        if (a.d_min > b.d_min) return .gt;
        return std.math.order(a.page_id, b.page_id);
    }
};

const BranchQueue = std.PriorityQueue(BranchItem, void, BranchItem.minOrder);
const KnnMaxHeap = std.PriorityQueue(KnnItem, void, KnnItem.maxOrder);

pub const MTree = struct {
    pager: pager.Pager,
    root_page: u32,
    height: u32,
    splits: u64,
    size: u64,

    pub fn init(alloc: std.mem.Allocator, max_pages: u32) !MTree {
        var pg = try pager.Pager.init(alloc, max_pages);
        const root = try pg.allocPage(.leaf);
        return .{
            .pager = pg,
            .root_page = root,
            .height = 1,
            .splits = 0,
            .size = 0,
        };
    }

    fn findParentSlot(self: *const MTree, parent_id: u32, child_id: u32) usize {
        const p = self.pager.getConst(parent_id);
        for (0..p.count) |i| {
            if (p.entries[i].child_page == child_id) return i;
        }
        unreachable;
    }

    /// Ciaccia M-Tree dynamic insert with radius expansion and split promotion.
    pub fn insert(self: *MTree, obj_id: u32, vec: *const metric.PointVec) !void {
        const new_entry = pager.Entry{
            .vec = vec.*,
            .parent_dist = 0.0,
            .radius = 0.0,
            .obj_id = obj_id,
            .child_page = INVALID_PAGE,
        };
        try self.insertIntoNode(self.root_page, new_entry, 0.0);
        self.size += 1;
    }

    fn insertIntoNode(self: *MTree, page_id: u32, entry_in: pager.Entry, d_to_parent: f32) !void {
        var cur_id = page_id;
        var cur_d_parent = d_to_parent;

        // Descend from internal nodes to target leaf, expanding covering radii along path
        while (true) {
            const p = self.pager.get(cur_id);
            if (p.kind == .leaf) break;

            // Choose routing object with minimum required radius enlargement (tie-break: min dist)
            var best_idx: usize = 0;
            var best_enlarge: f32 = std.math.inf(f32);
            var best_dist: f32 = std.math.inf(f32);

            for (0..p.count) |i| {
                const e = &p.entries[i];
                const d = metric.metricDist(&entry_in.vec, &e.vec);
                const enlarge = if (d <= e.radius) 0.0 else d - e.radius;
                if (enlarge < best_enlarge or (enlarge == best_enlarge and d < best_dist)) {
                    best_enlarge = enlarge;
                    best_dist = d;
                    best_idx = i;
                }
            }

            if (best_dist + entry_in.radius > p.entries[best_idx].radius) {
                p.entries[best_idx].radius = best_dist + entry_in.radius;
            }
            cur_id = p.entries[best_idx].child_page;
            cur_d_parent = best_dist;
        }

        // Insert into leaf `cur_id` (and split upward if full)
        var item = entry_in;
        item.parent_dist = cur_d_parent;
        try self.appendOrSplit(cur_id, item);
    }

    fn appendOrSplit(self: *MTree, page_id: u32, item: pager.Entry) error{OutOfPages}!void {
        const p = self.pager.get(page_id);
        if (p.count < NODE_CAP) {
            p.entries[p.count] = item;
            p.count += 1;
            if (item.child_page != INVALID_PAGE) {
                self.pager.get(item.child_page).parent_page = page_id;
            }
            return;
        }
        try self.splitNode(page_id, item);
    }

    /// Ciaccia mM_RAD two-pivot promotion and balanced assignment split.
    fn splitNode(self: *MTree, page_id: u32, extra: pager.Entry) error{OutOfPages}!void {
        self.splits += 1;

        var buf: [NODE_CAP + 1]pager.Entry = undefined;
        var kind: pager.PageKind = undefined;
        var parent_page: u32 = undefined;
        {
            const orig = self.pager.get(page_id);
            kind = orig.kind;
            parent_page = orig.parent_page;
            for (0..NODE_CAP) |i| {
                buf[i] = orig.entries[i];
            }
            buf[NODE_CAP] = extra;
        }

        const total = NODE_CAP + 1;

        // Precompute pairwise distances among the (NODE_CAP + 1) entries
        var dist_mat: [NODE_CAP + 1][NODE_CAP + 1]f32 = undefined;
        for (0..total) |i| {
            dist_mat[i][i] = 0.0;
            for (i + 1..total) |j| {
                const d = metric.metricDist(&buf[i].vec, &buf[j].vec);
                dist_mat[i][j] = d;
                dist_mat[j][i] = d;
            }
        }

        // mM_RAD pivot selection: minimize max(radius_1, radius_2)
        var best_p1: usize = 0;
        var best_p2: usize = 1;
        var best_max_rad: f32 = std.math.inf(f32);

        for (0..total) |i| {
            for (i + 1..total) |j| {
                var r1: f32 = 0.0;
                var r2: f32 = 0.0;
                for (0..total) |k| {
                    const d1 = dist_mat[i][k];
                    const d2 = dist_mat[j][k];
                    if (d1 <= d2) {
                        const cand = d1 + buf[k].radius;
                        if (cand > r1) r1 = cand;
                    } else {
                        const cand = d2 + buf[k].radius;
                        if (cand > r2) r2 = cand;
                    }
                }
                const mr = @max(r1, r2);
                if (mr < best_max_rad) {
                    best_max_rad = mr;
                    best_p1 = i;
                    best_p2 = j;
                }
            }
        }

        const right_page_id = try self.pager.allocPage(kind);

        // Partition entries into left (reusing `page_id`) and right (`right_page_id`),
        // enforcing at least 4 entries on each side to prevent degenerate splits.
        var assign_right: [NODE_CAP + 1]bool = @splat(false);
        var c_left: usize = 0;
        var c_right: usize = 0;
        for (0..total) |k| {
            if (k == best_p1) {
                assign_right[k] = false;
                c_left += 1;
            } else if (k == best_p2) {
                assign_right[k] = true;
                c_right += 1;
            } else if (dist_mat[best_p1][k] <= dist_mat[best_p2][k]) {
                assign_right[k] = false;
                c_left += 1;
            } else {
                assign_right[k] = true;
                c_right += 1;
            }
        }
        // Rebalance if heavily skewed
        while (c_left < 4) {
            for (0..total) |k| {
                if (assign_right[k] and k != best_p2) {
                    assign_right[k] = false;
                    c_left += 1;
                    c_right -= 1;
                    break;
                }
            }
        }
        while (c_right < 4) {
            for (0..total) |k| {
                if (!assign_right[k] and k != best_p1) {
                    assign_right[k] = true;
                    c_right += 1;
                    c_left -= 1;
                    break;
                }
            }
        }

        var rad1: f32 = 0.0;
        var rad2: f32 = 0.0;

        {
            const lp = self.pager.get(page_id);
            lp.count = 0;
            for (0..total) |k| {
                if (!assign_right[k]) {
                    var e = buf[k];
                    e.parent_dist = dist_mat[best_p1][k];
                    if (e.parent_dist + e.radius > rad1) rad1 = e.parent_dist + e.radius;
                    lp.entries[lp.count] = e;
                    lp.count += 1;
                    if (e.child_page != INVALID_PAGE) {
                        self.pager.get(e.child_page).parent_page = page_id;
                    }
                }
            }
        }
        {
            const rp = self.pager.get(right_page_id);
            rp.count = 0;
            for (0..total) |k| {
                if (assign_right[k]) {
                    var e = buf[k];
                    e.parent_dist = dist_mat[best_p2][k];
                    if (e.parent_dist + e.radius > rad2) rad2 = e.parent_dist + e.radius;
                    rp.entries[rp.count] = e;
                    rp.count += 1;
                    if (e.child_page != INVALID_PAGE) {
                        self.pager.get(e.child_page).parent_page = right_page_id;
                    }
                }
            }
        }

        var promo1 = pager.Entry{
            .vec = buf[best_p1].vec,
            .parent_dist = 0.0,
            .radius = rad1,
            .obj_id = buf[best_p1].obj_id,
            .child_page = page_id,
        };
        var promo2 = pager.Entry{
            .vec = buf[best_p2].vec,
            .parent_dist = 0.0,
            .radius = rad2,
            .obj_id = buf[best_p2].obj_id,
            .child_page = right_page_id,
        };

        if (parent_page == INVALID_PAGE) {
            // Root split: allocate a new internal root page
            const new_root_id = try self.pager.allocPage(.internal);
            const nr = self.pager.get(new_root_id);
            nr.entries[0] = promo1;
            nr.entries[1] = promo2;
            nr.count = 2;
            self.pager.get(page_id).parent_page = new_root_id;
            self.pager.get(right_page_id).parent_page = new_root_id;
            self.root_page = new_root_id;
            self.height += 1;
        } else {
            // Update existing slot for `page_id` in `parent_page`, then insert `promo2`
            const slot = self.findParentSlot(parent_page, page_id);
            const gp_id = self.pager.getConst(parent_page).parent_page;
            if (gp_id != INVALID_PAGE) {
                const gp = self.pager.getConst(gp_id);
                const p_slot = self.findParentSlot(gp_id, parent_page);
                promo1.parent_dist = metric.metricDist(&promo1.vec, &gp.entries[p_slot].vec);
                promo2.parent_dist = metric.metricDist(&promo2.vec, &gp.entries[p_slot].vec);
            }
            {
                const pp = self.pager.get(parent_page);
                pp.entries[slot] = promo1;
            }
            self.pager.get(page_id).parent_page = parent_page;
            self.pager.get(right_page_id).parent_page = parent_page;
            try self.appendOrSplit(parent_page, promo2);
        }
    }

    /// Triangle-inequality pruned Range Query: returns number of hits and XOR-digest.
    pub fn rangeSearch(
        self: *const MTree,
        q: *const metric.PointVec,
        radius_q: f32,
        out_ids: ?[]u32,
    ) struct { count: u32, xor_hash: u64 } {
        var acc_count: u32 = 0;
        var acc_xor: u64 = 0;
        self.rangeWalk(self.root_page, false, 0.0, q, radius_q, out_ids, &acc_count, &acc_xor);
        return .{ .count = acc_count, .xor_hash = acc_xor };
    }

    fn rangeWalk(
        self: *const MTree,
        page_id: u32,
        has_parent: bool,
        d_parent: f32,
        q: *const metric.PointVec,
        radius_q: f32,
        out_ids: ?[]u32,
        acc_count: *u32,
        acc_xor: *u64,
    ) void {
        const p = self.pager.getConst(page_id);
        if (p.kind == .leaf) {
            for (0..p.count) |i| {
                const e = &p.entries[i];
                // Pre-filter via triangle inequality: |d(O_p, q) - d(O, O_p)| > r(q)
                if (has_parent and @abs(d_parent - e.parent_dist) > radius_q) {
                    metric.g_triangle_pruned += 1;
                    continue;
                }
                const d = metric.metricDist(q, &e.vec);
                if (d <= radius_q) {
                    if (out_ids) |buf| {
                        if (acc_count.* < buf.len) {
                            buf[acc_count.*] = e.obj_id;
                        }
                    }
                    acc_count.* += 1;
                    acc_xor.* ^= (@as(u64, e.obj_id) + 1) *% 0x9e3779b97f4a7c15;
                }
            }
        } else {
            for (0..p.count) |i| {
                const e = &p.entries[i];
                // Pre-filter via triangle inequality: |d(O_p, q) - d(O_r, O_p)| > r(q) + r(O_r)
                if (has_parent and @abs(d_parent - e.parent_dist) > radius_q + e.radius) {
                    metric.g_triangle_pruned += 1;
                    continue;
                }
                const d = metric.metricDist(q, &e.vec);
                if (d <= radius_q + e.radius) {
                    self.rangeWalk(e.child_page, true, d, q, radius_q, out_ids, acc_count, acc_xor);
                }
            }
        }
    }

    /// Best-First k-NN search using PriorityQueue ordered by d_min(node) + triangle pruning.
    pub fn knnSearch(
        self: *const MTree,
        alloc: std.mem.Allocator,
        q: *const metric.PointVec,
        k: usize,
        out_knn: []KnnItem,
    ) !usize {
        var pq: BranchQueue = .empty;
        defer pq.deinit(alloc);

        var knn_heap: KnnMaxHeap = .empty;
        defer knn_heap.deinit(alloc);

        try pq.push(alloc, .{ .page_id = self.root_page, .d_min = 0.0, .d_parent = -1.0 });

        var d_k: f32 = std.math.inf(f32);

        while (pq.pop()) |branch| {
            if (branch.d_min > d_k) break;

            const p = self.pager.getConst(branch.page_id);
            const has_parent = branch.d_parent >= 0.0;

            if (p.kind == .leaf) {
                for (0..p.count) |i| {
                    const e = &p.entries[i];
                    if (has_parent and @abs(branch.d_parent - e.parent_dist) > d_k) {
                        metric.g_triangle_pruned += 1;
                        continue;
                    }
                    const d = metric.metricDist(q, &e.vec);
                    if (knn_heap.items.len < k) {
                        try knn_heap.push(alloc, .{ .obj_id = e.obj_id, .dist = d });
                        if (knn_heap.items.len == k) {
                            d_k = knn_heap.peek().?.dist;
                        }
                    } else if (d < d_k) {
                        _ = knn_heap.pop();
                        try knn_heap.push(alloc, .{ .obj_id = e.obj_id, .dist = d });
                        d_k = knn_heap.peek().?.dist;
                    }
                }
            } else {
                for (0..p.count) |i| {
                    const e = &p.entries[i];
                    if (has_parent and @abs(branch.d_parent - e.parent_dist) > d_k + e.radius) {
                        metric.g_triangle_pruned += 1;
                        continue;
                    }
                    const d = metric.metricDist(q, &e.vec);
                    const d_min_child = @max(0.0, d - e.radius);
                    if (d_min_child <= d_k) {
                        try pq.push(alloc, .{
                            .page_id = e.child_page,
                            .d_min = d_min_child,
                            .d_parent = d,
                        });
                    }
                }
            }
        }

        const n = @min(knn_heap.items.len, out_knn.len);
        for (0..n) |i| {
            out_knn[i] = knn_heap.pop().?;
        }
        std.sort.insertion(KnnItem, out_knn[0..n], {}, KnnItem.ascOrder);
        return n;
    }
};
