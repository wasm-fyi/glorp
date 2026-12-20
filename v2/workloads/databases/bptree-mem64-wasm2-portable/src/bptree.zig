pub const ORDER: usize = 12;
pub const MAX_KEYS: usize = ORDER - 1; // 11
pub const MIN_KEYS: usize = ORDER / 2 - 1; // 5
pub const MAX_NODES: usize = 4096;
pub const NULL_IDX: u32 = 0xFFFF_FFFF;

pub const NodeKind = enum(u8) {
    free = 0,
    leaf = 1,
    internal = 2,
};

pub const Node = struct {
    kind: NodeKind = .free,
    num_keys: u16 = 0,
    next_leaf: u32 = NULL_IDX,
    prev_leaf: u32 = NULL_IDX,
    keys: [MAX_KEYS]u64 = @splat(0),
    vals: [MAX_KEYS]u64 = @splat(0),
    children: [ORDER]u32 = @splat(NULL_IDX),
};

const SplitResult = struct {
    promoted_key: u64,
    right_idx: u32,
};

pub const RangeStats = struct {
    count: u64,
    hash: u64,
};

pub const BPlusTree = struct {
    nodes: [MAX_NODES]Node = undefined,
    allocated: u32 = 0,
    free_head: u32 = NULL_IDX,
    root: u32 = NULL_IDX,
    first_leaf: u32 = NULL_IDX,
    len: u64 = 0,
    splits: u64 = 0,
    merges: u64 = 0,
    borrows: u64 = 0,

    pub fn reset(self: *BPlusTree) void {
        self.allocated = 0;
        self.free_head = NULL_IDX;
        self.root = NULL_IDX;
        self.first_leaf = NULL_IDX;
        self.len = 0;
        self.splits = 0;
        self.merges = 0;
        self.borrows = 0;
    }

    fn allocNode(self: *BPlusTree, kind: NodeKind) u32 {
        var idx: u32 = NULL_IDX;
        if (self.free_head != NULL_IDX) {
            idx = self.free_head;
            self.free_head = self.nodes[idx].next_leaf;
        } else {
            if (self.allocated >= MAX_NODES) unreachable;
            idx = self.allocated;
            self.allocated += 1;
        }
        self.nodes[idx] = .{ .kind = kind };
        return idx;
    }

    fn freeNode(self: *BPlusTree, idx: u32) void {
        self.nodes[idx].kind = .free;
        self.nodes[idx].num_keys = 0;
        self.nodes[idx].next_leaf = self.free_head;
        self.nodes[idx].prev_leaf = NULL_IDX;
        self.free_head = idx;
    }

    fn lowerBound(keys: []const u64, count: usize, key: u64) usize {
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            if (keys[mid] < key) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        return lo;
    }

    fn childIndexForKey(node: *const Node, key: u64) usize {
        var lo: usize = 0;
        var hi: usize = node.num_keys;
        while (lo < hi) {
            const mid = lo + ((hi - lo) >> 1);
            if (node.keys[mid] <= key) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        return lo;
    }

    pub fn get(self: *const BPlusTree, key: u64) ?u64 {
        if (self.root == NULL_IDX) return null;
        var cur = self.root;
        while (true) {
            const node = &self.nodes[cur];
            if (node.kind == .leaf) {
                const pos = lowerBound(&node.keys, node.num_keys, key);
                if (pos < node.num_keys and node.keys[pos] == key) {
                    return node.vals[pos];
                }
                return null;
            }
            const cidx = childIndexForKey(node, key);
            cur = node.children[cidx];
        }
    }

    pub fn insert(self: *BPlusTree, key: u64, val: u64) void {
        if (self.root == NULL_IDX) {
            const r = self.allocNode(.leaf);
            self.nodes[r].num_keys = 1;
            self.nodes[r].keys[0] = key;
            self.nodes[r].vals[0] = val;
            self.root = r;
            self.first_leaf = r;
            self.len = 1;
            return;
        }

        if (self.insertRecursive(self.root, key, val)) |split| {
            const new_root = self.allocNode(.internal);
            self.nodes[new_root].num_keys = 1;
            self.nodes[new_root].keys[0] = split.promoted_key;
            self.nodes[new_root].children[0] = self.root;
            self.nodes[new_root].children[1] = split.right_idx;
            self.root = new_root;
        }
    }

    fn insertRecursive(self: *BPlusTree, node_idx: u32, key: u64, val: u64) ?SplitResult {
        if (self.nodes[node_idx].kind == .leaf) {
            return self.insertIntoLeaf(node_idx, key, val);
        }

        const cidx = childIndexForKey(&self.nodes[node_idx], key);
        const child_idx = self.nodes[node_idx].children[cidx];
        const maybe_split = self.insertRecursive(child_idx, key, val);
        if (maybe_split == null) return null;

        const split = maybe_split.?;
        return self.insertIntoInternal(node_idx, cidx, split.promoted_key, split.right_idx);
    }

    fn insertIntoLeaf(self: *BPlusTree, leaf_idx: u32, key: u64, val: u64) ?SplitResult {
        const leaf = &self.nodes[leaf_idx];
        const n: usize = leaf.num_keys;
        const pos = lowerBound(&leaf.keys, n, key);

        if (pos < n and leaf.keys[pos] == key) {
            leaf.vals[pos] = val;
            return null;
        }

        self.len += 1;

        if (n < MAX_KEYS) {
            var i: usize = n;
            while (i > pos) : (i -= 1) {
                leaf.keys[i] = leaf.keys[i - 1];
                leaf.vals[i] = leaf.vals[i - 1];
            }
            leaf.keys[pos] = key;
            leaf.vals[pos] = val;
            leaf.num_keys = @intCast(n + 1);
            return null;
        }

        // Leaf is full: build temporary ORDER-element arrays and split
        var tmp_keys: [ORDER]u64 = undefined;
        var tmp_vals: [ORDER]u64 = undefined;
        for (0..pos) |i| {
            tmp_keys[i] = leaf.keys[i];
            tmp_vals[i] = leaf.vals[i];
        }
        tmp_keys[pos] = key;
        tmp_vals[pos] = val;
        for (pos..n) |i| {
            tmp_keys[i + 1] = leaf.keys[i];
            tmp_vals[i + 1] = leaf.vals[i];
        }

        const left_count: usize = ORDER / 2;
        const right_count: usize = ORDER - left_count;

        const right_idx = self.allocNode(.leaf);
        self.splits += 1;

        // Re-fetch pointer after allocNode
        const left = &self.nodes[leaf_idx];
        const right = &self.nodes[right_idx];

        left.num_keys = @intCast(left_count);
        for (0..left_count) |i| {
            left.keys[i] = tmp_keys[i];
            left.vals[i] = tmp_vals[i];
        }

        right.num_keys = @intCast(right_count);
        for (0..right_count) |i| {
            right.keys[i] = tmp_keys[left_count + i];
            right.vals[i] = tmp_vals[left_count + i];
        }

        // Maintain doubly-linked leaf chain
        const old_next = left.next_leaf;
        right.next_leaf = old_next;
        right.prev_leaf = leaf_idx;
        left.next_leaf = right_idx;
        if (old_next != NULL_IDX) {
            self.nodes[old_next].prev_leaf = right_idx;
        }

        return .{
            .promoted_key = right.keys[0],
            .right_idx = right_idx,
        };
    }

    fn insertIntoInternal(
        self: *BPlusTree,
        node_idx: u32,
        insert_pos: usize,
        sep_key: u64,
        right_child: u32,
    ) ?SplitResult {
        const node = &self.nodes[node_idx];
        const n: usize = node.num_keys;

        if (n < MAX_KEYS) {
            var i: usize = n;
            while (i > insert_pos) : (i -= 1) {
                node.keys[i] = node.keys[i - 1];
                node.children[i + 1] = node.children[i];
            }
            node.keys[insert_pos] = sep_key;
            node.children[insert_pos + 1] = right_child;
            node.num_keys = @intCast(n + 1);
            return null;
        }

        var tmp_keys: [ORDER]u64 = undefined;
        var tmp_children: [ORDER + 1]u32 = undefined;

        for (0..insert_pos) |i| {
            tmp_keys[i] = node.keys[i];
        }
        tmp_keys[insert_pos] = sep_key;
        for (insert_pos..n) |i| {
            tmp_keys[i + 1] = node.keys[i];
        }

        for (0..(insert_pos + 1)) |i| {
            tmp_children[i] = node.children[i];
        }
        tmp_children[insert_pos + 1] = right_child;
        for ((insert_pos + 1)..(n + 1)) |i| {
            tmp_children[i + 1] = node.children[i];
        }

        const mid: usize = ORDER / 2;
        const promoted = tmp_keys[mid];
        const right_keys: usize = ORDER - mid - 1;

        const right_idx = self.allocNode(.internal);
        self.splits += 1;

        const left = &self.nodes[node_idx];
        const right = &self.nodes[right_idx];

        left.num_keys = @intCast(mid);
        for (0..mid) |i| {
            left.keys[i] = tmp_keys[i];
            left.children[i] = tmp_children[i];
        }
        left.children[mid] = tmp_children[mid];

        right.num_keys = @intCast(right_keys);
        for (0..right_keys) |i| {
            right.keys[i] = tmp_keys[mid + 1 + i];
            right.children[i] = tmp_children[mid + 1 + i];
        }
        right.children[right_keys] = tmp_children[ORDER];

        return .{
            .promoted_key = promoted,
            .right_idx = right_idx,
        };
    }

    pub fn delete(self: *BPlusTree, key: u64) bool {
        if (self.root == NULL_IDX) return false;
        const removed = self.deleteRecursive(self.root, key);
        if (!removed) return false;

        self.len -= 1;

        const root_node = &self.nodes[self.root];
        if (root_node.kind == .internal and root_node.num_keys == 0) {
            const old_root = self.root;
            self.root = root_node.children[0];
            self.freeNode(old_root);
        } else if (root_node.kind == .leaf and root_node.num_keys == 0) {
            const old_root = self.root;
            self.root = NULL_IDX;
            self.first_leaf = NULL_IDX;
            self.freeNode(old_root);
        }
        return true;
    }

    fn deleteRecursive(self: *BPlusTree, node_idx: u32, key: u64) bool {
        if (self.nodes[node_idx].kind == .leaf) {
            const leaf = &self.nodes[node_idx];
            const n: usize = leaf.num_keys;
            const pos = lowerBound(&leaf.keys, n, key);
            if (pos >= n or leaf.keys[pos] != key) return false;
            var i: usize = pos;
            while (i + 1 < n) : (i += 1) {
                leaf.keys[i] = leaf.keys[i + 1];
                leaf.vals[i] = leaf.vals[i + 1];
            }
            leaf.num_keys = @intCast(n - 1);
            return true;
        }

        const cidx = childIndexForKey(&self.nodes[node_idx], key);
        const child_idx = self.nodes[node_idx].children[cidx];
        const removed = self.deleteRecursive(child_idx, key);
        if (!removed) return false;

        // Keep separator updated if leftmost key of non-zero leaf changed
        if (cidx > 0 and self.nodes[child_idx].kind == .leaf and self.nodes[child_idx].num_keys > 0) {
            self.nodes[node_idx].keys[cidx - 1] = self.nodes[child_idx].keys[0];
        }

        if (self.nodes[child_idx].num_keys < MIN_KEYS) {
            self.rebalanceChild(node_idx, cidx);
        }
        return true;
    }

    fn rebalanceChild(self: *BPlusTree, parent_idx: u32, cidx: usize) void {
        const parent = &self.nodes[parent_idx];
        const child_idx = parent.children[cidx];
        const is_leaf = self.nodes[child_idx].kind == .leaf;

        // Try borrowing from left sibling
        if (cidx > 0) {
            const left_idx = parent.children[cidx - 1];
            if (self.nodes[left_idx].num_keys > MIN_KEYS) {
                self.borrows += 1;
                if (is_leaf) {
                    self.borrowFromLeftLeaf(parent_idx, cidx, left_idx, child_idx);
                } else {
                    self.borrowFromLeftInternal(parent_idx, cidx, left_idx, child_idx);
                }
                return;
            }
        }

        // Try borrowing from right sibling
        if (cidx < parent.num_keys) {
            const right_idx = parent.children[cidx + 1];
            if (self.nodes[right_idx].num_keys > MIN_KEYS) {
                self.borrows += 1;
                if (is_leaf) {
                    self.borrowFromRightLeaf(parent_idx, cidx, child_idx, right_idx);
                } else {
                    self.borrowFromRightInternal(parent_idx, cidx, child_idx, right_idx);
                }
                return;
            }
        }

        // Otherwise merge with a sibling
        self.merges += 1;
        if (cidx > 0) {
            const left_idx = parent.children[cidx - 1];
            if (is_leaf) {
                self.mergeLeaves(parent_idx, cidx - 1, left_idx, child_idx);
            } else {
                self.mergeInternals(parent_idx, cidx - 1, left_idx, child_idx);
            }
        } else {
            const right_idx = parent.children[cidx + 1];
            if (is_leaf) {
                self.mergeLeaves(parent_idx, cidx, child_idx, right_idx);
            } else {
                self.mergeInternals(parent_idx, cidx, child_idx, right_idx);
            }
        }
    }

    fn borrowFromLeftLeaf(self: *BPlusTree, parent_idx: u32, cidx: usize, left_idx: u32, child_idx: u32) void {
        const left = &self.nodes[left_idx];
        const child = &self.nodes[child_idx];
        const cn: usize = child.num_keys;
        var i: usize = cn;
        while (i > 0) : (i -= 1) {
            child.keys[i] = child.keys[i - 1];
            child.vals[i] = child.vals[i - 1];
        }
        const ln: usize = left.num_keys;
        child.keys[0] = left.keys[ln - 1];
        child.vals[0] = left.vals[ln - 1];
        child.num_keys = @intCast(cn + 1);
        left.num_keys = @intCast(ln - 1);
        self.nodes[parent_idx].keys[cidx - 1] = child.keys[0];
    }

    fn borrowFromRightLeaf(self: *BPlusTree, parent_idx: u32, cidx: usize, child_idx: u32, right_idx: u32) void {
        const child = &self.nodes[child_idx];
        const right = &self.nodes[right_idx];
        const cn: usize = child.num_keys;
        child.keys[cn] = right.keys[0];
        child.vals[cn] = right.vals[0];
        child.num_keys = @intCast(cn + 1);

        const rn: usize = right.num_keys;
        for (0..(rn - 1)) |i| {
            right.keys[i] = right.keys[i + 1];
            right.vals[i] = right.vals[i + 1];
        }
        right.num_keys = @intCast(rn - 1);
        self.nodes[parent_idx].keys[cidx] = right.keys[0];
    }

    fn borrowFromLeftInternal(self: *BPlusTree, parent_idx: u32, cidx: usize, left_idx: u32, child_idx: u32) void {
        const parent = &self.nodes[parent_idx];
        const left = &self.nodes[left_idx];
        const child = &self.nodes[child_idx];
        const cn: usize = child.num_keys;

        var i: usize = cn;
        while (i > 0) : (i -= 1) {
            child.keys[i] = child.keys[i - 1];
            child.children[i + 1] = child.children[i];
        }
        child.children[1] = child.children[0];

        const ln: usize = left.num_keys;
        child.keys[0] = parent.keys[cidx - 1];
        child.children[0] = left.children[ln];
        child.num_keys = @intCast(cn + 1);

        parent.keys[cidx - 1] = left.keys[ln - 1];
        left.num_keys = @intCast(ln - 1);
    }

    fn borrowFromRightInternal(self: *BPlusTree, parent_idx: u32, cidx: usize, child_idx: u32, right_idx: u32) void {
        const parent = &self.nodes[parent_idx];
        const child = &self.nodes[child_idx];
        const right = &self.nodes[right_idx];
        const cn: usize = child.num_keys;

        child.keys[cn] = parent.keys[cidx];
        child.children[cn + 1] = right.children[0];
        child.num_keys = @intCast(cn + 1);

        parent.keys[cidx] = right.keys[0];

        const rn: usize = right.num_keys;
        for (0..(rn - 1)) |i| {
            right.keys[i] = right.keys[i + 1];
            right.children[i] = right.children[i + 1];
        }
        right.children[rn - 1] = right.children[rn];
        right.num_keys = @intCast(rn - 1);
    }

    fn mergeLeaves(self: *BPlusTree, parent_idx: u32, sep_idx: usize, left_idx: u32, right_idx: u32) void {
        const left = &self.nodes[left_idx];
        const right = &self.nodes[right_idx];
        const ln: usize = left.num_keys;
        const rn: usize = right.num_keys;

        for (0..rn) |i| {
            left.keys[ln + i] = right.keys[i];
            left.vals[ln + i] = right.vals[i];
        }
        left.num_keys = @intCast(ln + rn);

        const next_after = right.next_leaf;
        left.next_leaf = next_after;
        if (next_after != NULL_IDX) {
            self.nodes[next_after].prev_leaf = left_idx;
        }

        self.removeParentEntry(parent_idx, sep_idx);
        self.freeNode(right_idx);
    }

    fn mergeInternals(self: *BPlusTree, parent_idx: u32, sep_idx: usize, left_idx: u32, right_idx: u32) void {
        const parent = &self.nodes[parent_idx];
        const left = &self.nodes[left_idx];
        const right = &self.nodes[right_idx];
        const ln: usize = left.num_keys;
        const rn: usize = right.num_keys;

        left.keys[ln] = parent.keys[sep_idx];
        for (0..rn) |i| {
            left.keys[ln + 1 + i] = right.keys[i];
            left.children[ln + 1 + i] = right.children[i];
        }
        left.children[ln + 1 + rn] = right.children[rn];
        left.num_keys = @intCast(ln + 1 + rn);

        self.removeParentEntry(parent_idx, sep_idx);
        self.freeNode(right_idx);
    }

    fn removeParentEntry(self: *BPlusTree, parent_idx: u32, sep_idx: usize) void {
        const parent = &self.nodes[parent_idx];
        const pn: usize = parent.num_keys;
        var i: usize = sep_idx;
        while (i + 1 < pn) : (i += 1) {
            parent.keys[i] = parent.keys[i + 1];
            parent.children[i + 1] = parent.children[i + 2];
        }
        parent.num_keys = @intCast(pn - 1);
    }

    pub fn rangeScan(self: *const BPlusTree, low: u64, high: u64) RangeStats {
        var stats = RangeStats{ .count = 0, .hash = 0xcbf29ce484222325 };
        if (self.root == NULL_IDX or low > high) return stats;

        var cur = self.root;
        while (self.nodes[cur].kind == .internal) {
            const cidx = childIndexForKey(&self.nodes[cur], low);
            cur = self.nodes[cur].children[cidx];
        }

        while (cur != NULL_IDX) {
            const leaf = &self.nodes[cur];
            const n: usize = leaf.num_keys;
            var i: usize = if (stats.count == 0) lowerBound(&leaf.keys, n, low) else 0;
            while (i < n) : (i += 1) {
                const k = leaf.keys[i];
                if (k > high) return stats;
                stats.count += 1;
                stats.hash = (stats.hash ^ k) *% 0x100000001b3;
                stats.hash = (stats.hash ^ leaf.vals[i]) *% 0x100000001b3;
            }
            cur = leaf.next_leaf;
        }
        return stats;
    }

    pub fn verifyAndHashAll(self: *const BPlusTree) u64 {
        var h: u64 = 0xcbf29ce484222325;
        var count: u64 = 0;
        var prev_key: u64 = 0;
        var have_prev = false;
        var cur = self.first_leaf;
        var prev_idx: u32 = NULL_IDX;

        while (cur != NULL_IDX) {
            const leaf = &self.nodes[cur];
            if (leaf.kind != .leaf) return 0xDEAD_0001;
            if (leaf.prev_leaf != prev_idx) return 0xDEAD_0002;
            const n: usize = leaf.num_keys;
            for (0..n) |i| {
                const k = leaf.keys[i];
                if (have_prev and k <= prev_key) return 0xDEAD_0003;
                prev_key = k;
                have_prev = true;
                count += 1;
                h = (h ^ k) *% 0x100000001b3;
                h = (h ^ leaf.vals[i]) *% 0x100000001b3;
            }
            prev_idx = cur;
            cur = leaf.next_leaf;
        }
        if (count != self.len) return 0xDEAD_0004;
        return h ^ (count << 17) ^ (self.splits << 5) ^ (self.merges << 11) ^ self.borrows;
    }
};
