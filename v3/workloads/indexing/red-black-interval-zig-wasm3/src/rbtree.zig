const std = @import("std");

pub const NIL: u32 = 0;

pub const Color = enum(u8) {
    red = 0,
    black = 1,
};

pub const Node = struct {
    low: i64,
    high: i64,
    max_high: i64,
    id: u32,
    color: Color,
    left: u32,
    right: u32,
    parent: u32,
};

pub const IntervalTree = struct {
    nodes: []Node,
    free_stack: []u32,
    free_top: u32,
    alloc_cursor: u32,
    root: u32,
    count: u32,
    rotations: u64,

    pub fn init(alloc: std.mem.Allocator, capacity: u32) !IntervalTree {
        const nodes = try alloc.alloc(Node, capacity + 1);
        const free_stack = try alloc.alloc(u32, capacity + 1);
        nodes[NIL] = .{
            .low = 0,
            .high = 0,
            .max_high = std.math.minInt(i64),
            .id = 0,
            .color = .black,
            .left = NIL,
            .right = NIL,
            .parent = NIL,
        };
        return .{
            .nodes = nodes,
            .free_stack = free_stack,
            .free_top = 0,
            .alloc_cursor = 1,
            .root = NIL,
            .count = 0,
            .rotations = 0,
        };
    }

    fn allocNode(self: *IntervalTree, low: i64, high: i64, id: u32) ?u32 {
        var idx: u32 = NIL;
        if (self.free_top > 0) {
            self.free_top -= 1;
            idx = self.free_stack[self.free_top];
        } else if (self.alloc_cursor < self.nodes.len) {
            idx = self.alloc_cursor;
            self.alloc_cursor += 1;
        } else {
            return null;
        }
        self.nodes[idx] = .{
            .low = low,
            .high = high,
            .max_high = high,
            .id = id,
            .color = .red,
            .left = NIL,
            .right = NIL,
            .parent = NIL,
        };
        return idx;
    }

    fn freeNode(self: *IntervalTree, idx: u32) void {
        if (idx != NIL) {
            self.free_stack[self.free_top] = idx;
            self.free_top += 1;
        }
    }

    inline fn pullUp(self: *IntervalTree, idx: u32) void {
        if (idx == NIL) return;
        const n = &self.nodes[idx];
        var m = n.high;
        if (n.left != NIL and self.nodes[n.left].max_high > m) {
            m = self.nodes[n.left].max_high;
        }
        if (n.right != NIL and self.nodes[n.right].max_high > m) {
            m = self.nodes[n.right].max_high;
        }
        n.max_high = m;
    }

    fn updateAncestors(self: *IntervalTree, start: u32) void {
        var cur = start;
        while (cur != NIL) {
            self.pullUp(cur);
            cur = self.nodes[cur].parent;
        }
    }

    fn compareKey(a_low: i64, a_high: i64, a_id: u32, b: *const Node) i32 {
        if (a_low < b.low) return -1;
        if (a_low > b.low) return 1;
        if (a_high < b.high) return -1;
        if (a_high > b.high) return 1;
        if (a_id < b.id) return -1;
        if (a_id > b.id) return 1;
        return 0;
    }

    fn leftRotate(self: *IntervalTree, x: u32) void {
        const y = self.nodes[x].right;
        if (y == NIL) return;
        self.nodes[x].right = self.nodes[y].left;
        if (self.nodes[y].left != NIL) {
            self.nodes[self.nodes[y].left].parent = x;
        }
        self.nodes[y].parent = self.nodes[x].parent;
        if (self.nodes[x].parent == NIL) {
            self.root = y;
        } else if (x == self.nodes[self.nodes[x].parent].left) {
            self.nodes[self.nodes[x].parent].left = y;
        } else {
            self.nodes[self.nodes[x].parent].right = y;
        }
        self.nodes[y].left = x;
        self.nodes[x].parent = y;

        self.pullUp(x);
        self.pullUp(y);
        self.rotations += 1;
    }

    fn rightRotate(self: *IntervalTree, y: u32) void {
        const x = self.nodes[y].left;
        if (x == NIL) return;
        self.nodes[y].left = self.nodes[x].right;
        if (self.nodes[x].right != NIL) {
            self.nodes[self.nodes[x].right].parent = y;
        }
        self.nodes[x].parent = self.nodes[y].parent;
        if (self.nodes[y].parent == NIL) {
            self.root = x;
        } else if (y == self.nodes[self.nodes[y].parent].right) {
            self.nodes[self.nodes[y].parent].right = x;
        } else {
            self.nodes[self.nodes[y].parent].left = x;
        }
        self.nodes[x].right = y;
        self.nodes[y].parent = x;

        self.pullUp(y);
        self.pullUp(x);
        self.rotations += 1;
    }

    pub fn insert(self: *IntervalTree, low: i64, high: i64, id: u32) bool {
        const z = self.allocNode(low, high, id) orelse return false;
        var y: u32 = NIL;
        var x = self.root;
        while (x != NIL) {
            y = x;
            const cmp = compareKey(low, high, id, &self.nodes[x]);
            if (cmp < 0) {
                x = self.nodes[x].left;
            } else {
                x = self.nodes[x].right;
            }
        }
        self.nodes[z].parent = y;
        if (y == NIL) {
            self.root = z;
        } else if (compareKey(low, high, id, &self.nodes[y]) < 0) {
            self.nodes[y].left = z;
        } else {
            self.nodes[y].right = z;
        }
        self.count += 1;
        self.updateAncestors(y);
        self.insertFixup(z);
        return true;
    }

    fn insertFixup(self: *IntervalTree, z_init: u32) void {
        var z = z_init;
        while (self.nodes[self.nodes[z].parent].color == .red) {
            const p = self.nodes[z].parent;
            const g = self.nodes[p].parent;
            if (p == self.nodes[g].left) {
                const uncle = self.nodes[g].right;
                if (self.nodes[uncle].color == .red) {
                    self.nodes[p].color = .black;
                    self.nodes[uncle].color = .black;
                    self.nodes[g].color = .red;
                    z = g;
                } else {
                    if (z == self.nodes[p].right) {
                        z = p;
                        self.leftRotate(z);
                    }
                    const p2 = self.nodes[z].parent;
                    const g2 = self.nodes[p2].parent;
                    self.nodes[p2].color = .black;
                    self.nodes[g2].color = .red;
                    self.rightRotate(g2);
                }
            } else {
                const uncle = self.nodes[g].left;
                if (self.nodes[uncle].color == .red) {
                    self.nodes[p].color = .black;
                    self.nodes[uncle].color = .black;
                    self.nodes[g].color = .red;
                    z = g;
                } else {
                    if (z == self.nodes[p].left) {
                        z = p;
                        self.rightRotate(z);
                    }
                    const p2 = self.nodes[z].parent;
                    const g2 = self.nodes[p2].parent;
                    self.nodes[p2].color = .black;
                    self.nodes[g2].color = .red;
                    self.leftRotate(g2);
                }
            }
        }
        self.nodes[self.root].color = .black;
    }

    fn transplant(self: *IntervalTree, u: u32, v: u32) void {
        const up = self.nodes[u].parent;
        if (up == NIL) {
            self.root = v;
        } else if (u == self.nodes[up].left) {
            self.nodes[up].left = v;
        } else {
            self.nodes[up].right = v;
        }
        self.nodes[v].parent = up;
    }

    fn subtreeMin(self: *const IntervalTree, start: u32) u32 {
        var cur = start;
        while (cur != NIL and self.nodes[cur].left != NIL) {
            cur = self.nodes[cur].left;
        }
        return cur;
    }

    pub fn findNode(self: *const IntervalTree, low: i64, high: i64, id: u32) u32 {
        var cur = self.root;
        while (cur != NIL) {
            const cmp = compareKey(low, high, id, &self.nodes[cur]);
            if (cmp == 0) return cur;
            cur = if (cmp < 0) self.nodes[cur].left else self.nodes[cur].right;
        }
        return NIL;
    }

    pub fn deleteInterval(self: *IntervalTree, low: i64, high: i64, id: u32) bool {
        const z = self.findNode(low, high, id);
        if (z == NIL) return false;

        var y = z;
        var y_orig_color = self.nodes[y].color;
        var x: u32 = NIL;
        var fix_parent: u32 = NIL;

        if (self.nodes[z].left == NIL) {
            x = self.nodes[z].right;
            fix_parent = self.nodes[z].parent;
            self.transplant(z, x);
        } else if (self.nodes[z].right == NIL) {
            x = self.nodes[z].left;
            fix_parent = self.nodes[z].parent;
            self.transplant(z, x);
        } else {
            y = self.subtreeMin(self.nodes[z].right);
            y_orig_color = self.nodes[y].color;
            x = self.nodes[y].right;
            if (self.nodes[y].parent == z) {
                self.nodes[x].parent = y;
                fix_parent = y;
            } else {
                fix_parent = self.nodes[y].parent;
                self.transplant(y, x);
                self.nodes[y].right = self.nodes[z].right;
                self.nodes[self.nodes[y].right].parent = y;
            }
            self.transplant(z, y);
            self.nodes[y].left = self.nodes[z].left;
            self.nodes[self.nodes[y].left].parent = y;
            self.nodes[y].color = self.nodes[z].color;
            self.pullUp(y);
        }

        self.updateAncestors(fix_parent);
        self.freeNode(z);
        self.count -= 1;

        if (y_orig_color == .black) {
            self.deleteFixup(x);
        }
        self.nodes[NIL].parent = NIL;
        return true;
    }

    fn deleteFixup(self: *IntervalTree, x_init: u32) void {
        var x = x_init;
        while (x != self.root and self.nodes[x].color == .black) {
            const p = self.nodes[x].parent;
            if (x == self.nodes[p].left) {
                var w = self.nodes[p].right;
                if (self.nodes[w].color == .red) {
                    self.nodes[w].color = .black;
                    self.nodes[p].color = .red;
                    self.leftRotate(p);
                    w = self.nodes[p].right;
                }
                if (self.nodes[self.nodes[w].left].color == .black and self.nodes[self.nodes[w].right].color == .black) {
                    self.nodes[w].color = .red;
                    x = p;
                } else {
                    if (self.nodes[self.nodes[w].right].color == .black) {
                        self.nodes[self.nodes[w].left].color = .black;
                        self.nodes[w].color = .red;
                        self.rightRotate(w);
                        w = self.nodes[p].right;
                    }
                    self.nodes[w].color = self.nodes[p].color;
                    self.nodes[p].color = .black;
                    self.nodes[self.nodes[w].right].color = .black;
                    self.leftRotate(p);
                    x = self.root;
                }
            } else {
                var w = self.nodes[p].left;
                if (self.nodes[w].color == .red) {
                    self.nodes[w].color = .black;
                    self.nodes[p].color = .red;
                    self.rightRotate(p);
                    w = self.nodes[p].left;
                }
                if (self.nodes[self.nodes[w].right].color == .black and self.nodes[self.nodes[w].left].color == .black) {
                    self.nodes[w].color = .red;
                    x = p;
                } else {
                    if (self.nodes[self.nodes[w].left].color == .black) {
                        self.nodes[self.nodes[w].right].color = .black;
                        self.nodes[w].color = .red;
                        self.leftRotate(w);
                        w = self.nodes[p].left;
                    }
                    self.nodes[w].color = self.nodes[p].color;
                    self.nodes[p].color = .black;
                    self.nodes[self.nodes[w].left].color = .black;
                    self.rightRotate(p);
                    x = self.root;
                }
            }
        }
        self.nodes[x].color = .black;
    }

    pub const VerifyResult = struct {
        ok: bool,
        black_height: u32,
        node_count: u32,
    };

    pub fn verify(self: *const IntervalTree) VerifyResult {
        if (self.nodes[NIL].color != .black) return .{ .ok = false, .black_height = 0, .node_count = 0 };
        if (self.root == NIL) {
            return .{ .ok = self.count == 0, .black_height = 1, .node_count = 0 };
        }
        if (self.nodes[self.root].color != .black or self.nodes[self.root].parent != NIL) {
            return .{ .ok = false, .black_height = 0, .node_count = 0 };
        }
        var total_seen: u32 = 0;
        const bh = self.verifySubtree(self.root, null, null, &total_seen) orelse {
            return .{ .ok = false, .black_height = 0, .node_count = 0 };
        };
        if (total_seen != self.count) return .{ .ok = false, .black_height = 0, .node_count = 0 };
        return .{ .ok = true, .black_height = bh, .node_count = total_seen };
    }

    fn verifySubtree(
        self: *const IntervalTree,
        idx: u32,
        min_bound: ?*const Node,
        max_bound: ?*const Node,
        seen: *u32,
    ) ?u32 {
        if (idx == NIL) return 1;
        seen.* += 1;
        const n = &self.nodes[idx];

        if (min_bound) |mb| {
            if (compareKey(n.low, n.high, n.id, mb) <= 0) return null;
        }
        if (max_bound) |xb| {
            if (compareKey(n.low, n.high, n.id, xb) >= 0) return null;
        }

        if (n.color == .red) {
            if (self.nodes[n.left].color == .red or self.nodes[n.right].color == .red) return null;
        }
        if (n.left != NIL and self.nodes[n.left].parent != idx) return null;
        if (n.right != NIL and self.nodes[n.right].parent != idx) return null;

        var expected_max = n.high;
        if (n.left != NIL and self.nodes[n.left].max_high > expected_max) {
            expected_max = self.nodes[n.left].max_high;
        }
        if (n.right != NIL and self.nodes[n.right].max_high > expected_max) {
            expected_max = self.nodes[n.right].max_high;
        }
        if (n.max_high != expected_max) return null;

        const lh = self.verifySubtree(n.left, min_bound, n, seen) orelse return null;
        const rh = self.verifySubtree(n.right, n, max_bound, seen) orelse return null;
        if (lh != rh) return null;
        return lh + @as(u32, if (n.color == .black) 1 else 0);
    }
};
