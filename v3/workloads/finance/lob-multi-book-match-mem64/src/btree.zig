const types = @import("types.zig");

const NULL_IDX = types.NULL_IDX;
const MAX_BTREE_NODES = types.MAX_BTREE_NODES;

/// Order-16 B-Tree (t = 8 -> min keys = 7, max keys = 15, max children = 16)
/// mapping signed price ticks (`i64`) -> `PriceLevel` arena slot (`u32`).
/// All nodes live in a shared Memory64 pool so 32 books (16 symbols x Bid/Ask)
/// operate with zero heap allocations and O(log_16 L) best-level lookup.
pub const T: usize = 8;
pub const MAX_KEYS: usize = 2 * T - 1; // 15
pub const MAX_CHILDREN: usize = 2 * T; // 16

pub const BTreeNode = struct {
    keys: [MAX_KEYS]i64,
    vals: [MAX_KEYS]u32,
    children: [MAX_CHILDREN]u32,
    count: u16,
    is_leaf: u8,
    _pad: u8,
};

pub const BTreePool = struct {
    nodes: [MAX_BTREE_NODES]BTreeNode,
    free_stack: [MAX_BTREE_NODES]u32,
    free_top: u32,
    bump: u32,

    pub fn reset(self: *BTreePool) void {
        self.free_top = 0;
        self.bump = 0;
    }

    pub fn allocNode(self: *BTreePool, is_leaf: bool) u32 {
        var idx: u32 = undefined;
        if (self.free_top > 0) {
            self.free_top -= 1;
            idx = self.free_stack[self.free_top];
        } else {
            idx = self.bump;
            self.bump += 1;
        }
        self.nodes[idx] = .{
            .keys = @splat(0),
            .vals = @splat(NULL_IDX),
            .children = @splat(NULL_IDX),
            .count = 0,
            .is_leaf = if (is_leaf) 1 else 0,
            ._pad = 0,
        };
        return idx;
    }

    pub fn freeNode(self: *BTreePool, idx: u32) void {
        if (self.free_top < MAX_BTREE_NODES) {
            self.free_stack[self.free_top] = idx;
            self.free_top += 1;
        }
    }
};

pub const KeyVal = struct {
    price: i64,
    level_idx: u32,
};

pub const PriceBTree = struct {
    root: u32 = NULL_IDX,
    level_count: u32 = 0,

    pub fn reset(self: *PriceBTree) void {
        self.root = NULL_IDX;
        self.level_count = 0;
    }

    /// Binary search inside a B-Tree node for `price`.
    inline fn findSlot(node: *const BTreeNode, price: i64) usize {
        var lo: usize = 0;
        var hi: usize = node.count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            if (node.keys[mid] < price) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        return lo;
    }

    pub fn find(self: *const PriceBTree, pool: *const BTreePool, price: i64) ?u32 {
        var curr = self.root;
        while (curr != NULL_IDX) {
            const node = &pool.nodes[curr];
            const i = findSlot(node, price);
            if (i < node.count and node.keys[i] == price) {
                @branchHint(.likely);
                return node.vals[i];
            }
            if (node.is_leaf != 0) return null;
            curr = node.children[i];
        }
        return null;
    }

    /// Minimum key (Best Ask) in O(height).
    pub fn minEntry(self: *const PriceBTree, pool: *const BTreePool) ?KeyVal {
        if (self.root == NULL_IDX) return null;
        var curr = self.root;
        while (true) {
            const node = &pool.nodes[curr];
            if (node.count == 0) return null;
            if (node.is_leaf != 0) {
                return .{ .price = node.keys[0], .level_idx = node.vals[0] };
            }
            curr = node.children[0];
        }
    }

    /// Maximum key (Best Bid) in O(height).
    pub fn maxEntry(self: *const PriceBTree, pool: *const BTreePool) ?KeyVal {
        if (self.root == NULL_IDX) return null;
        var curr = self.root;
        while (true) {
            const node = &pool.nodes[curr];
            if (node.count == 0) return null;
            if (node.is_leaf != 0) {
                const last = node.count - 1;
                return .{ .price = node.keys[last], .level_idx = node.vals[last] };
            }
            curr = node.children[node.count];
        }
    }

    fn splitChild(pool: *BTreePool, parent_idx: u32, child_pos: usize) void {
        const y_idx = pool.nodes[parent_idx].children[child_pos];
        const y_is_leaf = pool.nodes[y_idx].is_leaf != 0;
        const z_idx = pool.allocNode(y_is_leaf);

        // Copy upper half of y (T - 1 keys) into z
        const z = &pool.nodes[z_idx];
        const y = &pool.nodes[y_idx];
        z.count = T - 1;
        for (0..(T - 1)) |j| {
            z.keys[j] = y.keys[j + T];
            z.vals[j] = y.vals[j + T];
        }
        if (!y_is_leaf) {
            for (0..T) |j| {
                z.children[j] = y.children[j + T];
            }
        }
        const median_key = y.keys[T - 1];
        const median_val = y.vals[T - 1];
        y.count = T - 1;

        // Shift parent children & keys right to make room
        const p = &pool.nodes[parent_idx];
        var j: usize = p.count;
        while (j > child_pos) : (j -= 1) {
            p.children[j + 1] = p.children[j];
            p.keys[j] = p.keys[j - 1];
            p.vals[j] = p.vals[j - 1];
        }
        p.children[child_pos + 1] = z_idx;
        p.keys[child_pos] = median_key;
        p.vals[child_pos] = median_val;
        p.count += 1;
    }

    fn insertNonFull(pool: *BTreePool, node_idx: u32, price: i64, level_idx: u32) bool {
        var curr = node_idx;
        while (true) {
            const node = &pool.nodes[curr];
            var i = findSlot(node, price);
            if (i < node.count and node.keys[i] == price) {
                node.vals[i] = level_idx;
                return false;
            }
            if (node.is_leaf != 0) {
                var j: usize = node.count;
                while (j > i) : (j -= 1) {
                    node.keys[j] = node.keys[j - 1];
                    node.vals[j] = node.vals[j - 1];
                }
                node.keys[i] = price;
                node.vals[i] = level_idx;
                node.count += 1;
                return true;
            }
            const child_idx = node.children[i];
            if (pool.nodes[child_idx].count == MAX_KEYS) {
                @branchHint(.unlikely);
                splitChild(pool, curr, i);
                if (pool.nodes[curr].keys[i] == price) {
                    pool.nodes[curr].vals[i] = level_idx;
                    return false;
                }
                if (price > pool.nodes[curr].keys[i]) {
                    i += 1;
                }
            }
            curr = pool.nodes[curr].children[i];
        }
    }

    pub fn insert(self: *PriceBTree, pool: *BTreePool, price: i64, level_idx: u32) void {
        if (self.root == NULL_IDX) {
            const r = pool.allocNode(true);
            pool.nodes[r].keys[0] = price;
            pool.nodes[r].vals[0] = level_idx;
            pool.nodes[r].count = 1;
            self.root = r;
            self.level_count = 1;
            return;
        }
        if (pool.nodes[self.root].count == MAX_KEYS) {
            @branchHint(.unlikely);
            const s = pool.allocNode(false);
            pool.nodes[s].children[0] = self.root;
            self.root = s;
            splitChild(pool, s, 0);
        }
        if (insertNonFull(pool, self.root, price, level_idx)) {
            self.level_count += 1;
        }
    }

    fn getPredecessor(pool: *const BTreePool, node_idx: u32) KeyVal {
        var curr = node_idx;
        while (pool.nodes[curr].is_leaf == 0) {
            curr = pool.nodes[curr].children[pool.nodes[curr].count];
        }
        const n = &pool.nodes[curr];
        return .{ .price = n.keys[n.count - 1], .level_idx = n.vals[n.count - 1] };
    }

    fn getSuccessor(pool: *const BTreePool, node_idx: u32) KeyVal {
        var curr = node_idx;
        while (pool.nodes[curr].is_leaf == 0) {
            curr = pool.nodes[curr].children[0];
        }
        const n = &pool.nodes[curr];
        return .{ .price = n.keys[0], .level_idx = n.vals[0] };
    }

    fn borrowFromPrev(pool: *BTreePool, parent_idx: u32, idx: usize) void {
        const p = &pool.nodes[parent_idx];
        const child_idx = p.children[idx];
        const sib_idx = p.children[idx - 1];
        const child = &pool.nodes[child_idx];
        const sib = &pool.nodes[sib_idx];

        var i: usize = child.count;
        while (i > 0) : (i -= 1) {
            child.keys[i] = child.keys[i - 1];
            child.vals[i] = child.vals[i - 1];
        }
        if (child.is_leaf == 0) {
            var c: usize = child.count + 1;
            while (c > 0) : (c -= 1) {
                child.children[c] = child.children[c - 1];
            }
            child.children[0] = sib.children[sib.count];
        }
        child.keys[0] = p.keys[idx - 1];
        child.vals[0] = p.vals[idx - 1];
        p.keys[idx - 1] = sib.keys[sib.count - 1];
        p.vals[idx - 1] = sib.vals[sib.count - 1];

        child.count += 1;
        sib.count -= 1;
    }

    fn borrowFromNext(pool: *BTreePool, parent_idx: u32, idx: usize) void {
        const p = &pool.nodes[parent_idx];
        const child_idx = p.children[idx];
        const sib_idx = p.children[idx + 1];
        const child = &pool.nodes[child_idx];
        const sib = &pool.nodes[sib_idx];

        child.keys[child.count] = p.keys[idx];
        child.vals[child.count] = p.vals[idx];
        if (child.is_leaf == 0) {
            child.children[child.count + 1] = sib.children[0];
        }
        p.keys[idx] = sib.keys[0];
        p.vals[idx] = sib.vals[0];

        var i: usize = 1;
        while (i < sib.count) : (i += 1) {
            sib.keys[i - 1] = sib.keys[i];
            sib.vals[i - 1] = sib.vals[i];
        }
        if (sib.is_leaf == 0) {
            var c: usize = 1;
            while (c <= sib.count) : (c += 1) {
                sib.children[c - 1] = sib.children[c];
            }
        }
        child.count += 1;
        sib.count -= 1;
    }

    fn mergeChildren(pool: *BTreePool, parent_idx: u32, idx: usize) void {
        const p = &pool.nodes[parent_idx];
        const child_idx = p.children[idx];
        const sib_idx = p.children[idx + 1];
        const child = &pool.nodes[child_idx];
        const sib = &pool.nodes[sib_idx];

        child.keys[T - 1] = p.keys[idx];
        child.vals[T - 1] = p.vals[idx];

        for (0..sib.count) |i| {
            child.keys[i + T] = sib.keys[i];
            child.vals[i + T] = sib.vals[i];
        }
        if (child.is_leaf == 0) {
            for (0..(sib.count + 1)) |i| {
                child.children[i + T] = sib.children[i];
            }
        }

        var i: usize = idx + 1;
        while (i < p.count) : (i += 1) {
            p.keys[i - 1] = p.keys[i];
            p.vals[i - 1] = p.vals[i];
        }
        var c: usize = idx + 2;
        while (c <= p.count) : (c += 1) {
            p.children[c - 1] = p.children[c];
        }

        child.count += sib.count + 1;
        p.count -= 1;
        pool.freeNode(sib_idx);
    }

    fn fillChild(pool: *BTreePool, parent_idx: u32, idx: usize) void {
        const p = &pool.nodes[parent_idx];
        if (idx > 0 and pool.nodes[p.children[idx - 1]].count >= T) {
            borrowFromPrev(pool, parent_idx, idx);
        } else if (idx < p.count and pool.nodes[p.children[idx + 1]].count >= T) {
            borrowFromNext(pool, parent_idx, idx);
        } else {
            if (idx < p.count) {
                mergeChildren(pool, parent_idx, idx);
            } else {
                mergeChildren(pool, parent_idx, idx - 1);
            }
        }
    }

    fn removeFromNode(pool: *BTreePool, node_idx: u32, price: i64) bool {
        const node = &pool.nodes[node_idx];
        const idx = findSlot(node, price);

        if (idx < node.count and node.keys[idx] == price) {
            if (node.is_leaf != 0) {
                var i: usize = idx + 1;
                while (i < node.count) : (i += 1) {
                    node.keys[i - 1] = node.keys[i];
                    node.vals[i - 1] = node.vals[i];
                }
                node.count -= 1;
                return true;
            }
            // Internal node removal
            const left_child = node.children[idx];
            const right_child = node.children[idx + 1];
            if (pool.nodes[left_child].count >= T) {
                const pred = getPredecessor(pool, left_child);
                pool.nodes[node_idx].keys[idx] = pred.price;
                pool.nodes[node_idx].vals[idx] = pred.level_idx;
                return removeFromNode(pool, left_child, pred.price);
            } else if (pool.nodes[right_child].count >= T) {
                const succ = getSuccessor(pool, right_child);
                pool.nodes[node_idx].keys[idx] = succ.price;
                pool.nodes[node_idx].vals[idx] = succ.level_idx;
                return removeFromNode(pool, right_child, succ.price);
            } else {
                mergeChildren(pool, node_idx, idx);
                return removeFromNode(pool, left_child, price);
            }
        }

        if (node.is_leaf != 0) return false;

        const flag_last = (idx == node.count);
        if (pool.nodes[node.children[idx]].count < T) {
            fillChild(pool, node_idx, idx);
        }
        const n2 = &pool.nodes[node_idx];
        if (flag_last and idx > n2.count) {
            return removeFromNode(pool, n2.children[idx - 1], price);
        } else {
            return removeFromNode(pool, n2.children[idx], price);
        }
    }

    pub fn remove(self: *PriceBTree, pool: *BTreePool, price: i64) bool {
        if (self.root == NULL_IDX) return false;
        const removed = removeFromNode(pool, self.root, price);
        if (removed) {
            self.level_count -= 1;
            if (pool.nodes[self.root].count == 0) {
                const old_root = self.root;
                if (pool.nodes[old_root].is_leaf != 0) {
                    self.root = NULL_IDX;
                } else {
                    self.root = pool.nodes[old_root].children[0];
                }
                pool.freeNode(old_root);
            }
        }
        return removed;
    }

    /// Collect top-K price levels in ascending (ask) or descending (bid) order.
    pub fn collectTop(
        self: *const PriceBTree,
        pool: *const BTreePool,
        descending: bool,
        out: []KeyVal,
    ) usize {
        if (self.root == NULL_IDX or out.len == 0) return 0;
        var written: usize = 0;
        collectNode(pool, self.root, descending, out, &written);
        return written;
    }

    fn collectNode(
        pool: *const BTreePool,
        node_idx: u32,
        descending: bool,
        out: []KeyVal,
        written: *usize,
    ) void {
        if (written.* >= out.len or node_idx == NULL_IDX) return;
        const node = &pool.nodes[node_idx];
        if (!descending) {
            for (0..node.count) |i| {
                if (node.is_leaf == 0) {
                    collectNode(pool, node.children[i], false, out, written);
                    if (written.* >= out.len) return;
                }
                out[written.*] = .{ .price = node.keys[i], .level_idx = node.vals[i] };
                written.* += 1;
                if (written.* >= out.len) return;
            }
            if (node.is_leaf == 0) {
                collectNode(pool, node.children[node.count], false, out, written);
            }
        } else {
            if (node.is_leaf == 0) {
                collectNode(pool, node.children[node.count], true, out, written);
                if (written.* >= out.len) return;
            }
            var i: usize = node.count;
            while (i > 0) : (i -= 1) {
                out[written.*] = .{ .price = node.keys[i - 1], .level_idx = node.vals[i - 1] };
                written.* += 1;
                if (written.* >= out.len) return;
                if (node.is_leaf == 0) {
                    collectNode(pool, node.children[i - 1], true, out, written);
                    if (written.* >= out.len) return;
                }
            }
        }
    }
};
