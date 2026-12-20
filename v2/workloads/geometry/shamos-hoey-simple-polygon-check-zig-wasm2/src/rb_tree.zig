const std = @import("std");

pub const Vec2 = struct {
    x: f64,
    y: f64,
};

pub const Segment = struct {
    id: usize,
    lx: f64,
    ly: f64,
    rx: f64,
    ry: f64,

    pub fn yAtX(self: Segment, x: f64) f64 {
        const dx = self.rx - self.lx;
        if (@abs(dx) <= 1e-13) {
            return @min(self.ly, self.ry);
        }
        return self.ly + (self.ry - self.ly) * ((x - self.lx) / dx);
    }
};

pub const Color = enum(u1) { red, black };
pub const NIL: usize = std.math.maxInt(usize);

pub const RbNode = struct {
    seg_id: usize,
    left: usize,
    right: usize,
    parent: usize,
    color: Color,
};

/// Active-segment Red-Black Tree ordered by sweep-line y at current `sweep_x`.
pub const ActiveSegRbTree = struct {
    nodes: []RbNode,
    seg_to_node: []usize,
    segs: []const Segment,
    root: usize,
    free_head: usize,
    count: usize,

    pub fn init(allocator: std.mem.Allocator, segs: []const Segment) !ActiveSegRbTree {
        const n = segs.len;
        const nodes = try allocator.alloc(RbNode, n);
        const seg_to_node = try allocator.alloc(usize, n);
        @memset(seg_to_node, NIL);
        return .{
            .nodes = nodes,
            .seg_to_node = seg_to_node,
            .segs = segs,
            .root = NIL,
            .free_head = 0,
            .count = 0,
        };
    }

    fn compareSegs(self: *const ActiveSegRbTree, a_id: usize, b_id: usize, sweep_x: f64) i32 {
        if (a_id == b_id) return 0;
        const a = self.segs[a_id];
        const b = self.segs[b_id];
        const ya = a.yAtX(sweep_x);
        const yb = b.yAtX(sweep_x);
        if (@abs(ya - yb) > 1e-11) {
            return if (ya < yb) -1 else 1;
        }
        // Tie-break slightly to the right of sweep_x
        const eps_x = sweep_x + 1e-4;
        const ya2 = a.yAtX(eps_x);
        const yb2 = b.yAtX(eps_x);
        if (@abs(ya2 - yb2) > 1e-12) {
            return if (ya2 < yb2) -1 else 1;
        }
        return if (a_id < b_id) -1 else 1;
    }

    fn leftRotate(self: *ActiveSegRbTree, x: usize) void {
        const y = self.nodes[x].right;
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
    }

    fn rightRotate(self: *ActiveSegRbTree, y: usize) void {
        const x = self.nodes[y].left;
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
    }

    inline fn nodeColor(self: *const ActiveSegRbTree, idx: usize) Color {
        if (idx == NIL) return .black;
        return self.nodes[idx].color;
    }

    pub fn insert(self: *ActiveSegRbTree, seg_id: usize, sweep_x: f64) usize {
        const z = self.free_head;
        self.free_head += 1;
        self.count += 1;
        self.nodes[z] = .{
            .seg_id = seg_id,
            .left = NIL,
            .right = NIL,
            .parent = NIL,
            .color = .red,
        };
        self.seg_to_node[seg_id] = z;

        var y: usize = NIL;
        var x = self.root;
        while (x != NIL) {
            y = x;
            if (self.compareSegs(seg_id, self.nodes[x].seg_id, sweep_x) < 0) {
                x = self.nodes[x].left;
            } else {
                x = self.nodes[x].right;
            }
        }
        self.nodes[z].parent = y;
        if (y == NIL) {
            self.root = z;
        } else if (self.compareSegs(seg_id, self.nodes[y].seg_id, sweep_x) < 0) {
            self.nodes[y].left = z;
        } else {
            self.nodes[y].right = z;
        }

        self.insertFixup(z);
        return z;
    }

    fn insertFixup(self: *ActiveSegRbTree, z_in: usize) void {
        var z = z_in;
        while (self.nodes[z].parent != NIL and self.nodeColor(self.nodes[z].parent) == .red) {
            const p = self.nodes[z].parent;
            const gp = self.nodes[p].parent;
            if (gp == NIL) break;
            if (p == self.nodes[gp].left) {
                const uncle = self.nodes[gp].right;
                if (self.nodeColor(uncle) == .red) {
                    self.nodes[p].color = .black;
                    self.nodes[uncle].color = .black;
                    self.nodes[gp].color = .red;
                    z = gp;
                } else {
                    if (z == self.nodes[p].right) {
                        z = p;
                        self.leftRotate(z);
                    }
                    const p2 = self.nodes[z].parent;
                    const gp2 = self.nodes[p2].parent;
                    self.nodes[p2].color = .black;
                    self.nodes[gp2].color = .red;
                    self.rightRotate(gp2);
                }
            } else {
                const uncle = self.nodes[gp].left;
                if (self.nodeColor(uncle) == .red) {
                    self.nodes[p].color = .black;
                    self.nodes[uncle].color = .black;
                    self.nodes[gp].color = .red;
                    z = gp;
                } else {
                    if (z == self.nodes[p].left) {
                        z = p;
                        self.rightRotate(z);
                    }
                    const p2 = self.nodes[z].parent;
                    const gp2 = self.nodes[p2].parent;
                    self.nodes[p2].color = .black;
                    self.nodes[gp2].color = .red;
                    self.leftRotate(gp2);
                }
            }
        }
        if (self.root != NIL) {
            self.nodes[self.root].color = .black;
        }
    }

    fn transplant(self: *ActiveSegRbTree, u: usize, v: usize) void {
        const p = self.nodes[u].parent;
        if (p == NIL) {
            self.root = v;
        } else if (u == self.nodes[p].left) {
            self.nodes[p].left = v;
        } else {
            self.nodes[p].right = v;
        }
        if (v != NIL) {
            self.nodes[v].parent = p;
        }
    }

    fn minimum(self: *const ActiveSegRbTree, x_in: usize) usize {
        var x = x_in;
        while (x != NIL and self.nodes[x].left != NIL) {
            x = self.nodes[x].left;
        }
        return x;
    }

    fn maximum(self: *const ActiveSegRbTree, x_in: usize) usize {
        var x = x_in;
        while (x != NIL and self.nodes[x].right != NIL) {
            x = self.nodes[x].right;
        }
        return x;
    }

    pub fn predecessor(self: *const ActiveSegRbTree, x_in: usize) usize {
        if (x_in == NIL) return NIL;
        if (self.nodes[x_in].left != NIL) {
            return self.maximum(self.nodes[x_in].left);
        }
        var x = x_in;
        var y = self.nodes[x].parent;
        while (y != NIL and x == self.nodes[y].left) {
            x = y;
            y = self.nodes[y].parent;
        }
        return y;
    }

    pub fn successor(self: *const ActiveSegRbTree, x_in: usize) usize {
        if (x_in == NIL) return NIL;
        if (self.nodes[x_in].right != NIL) {
            return self.minimum(self.nodes[x_in].right);
        }
        var x = x_in;
        var y = self.nodes[x].parent;
        while (y != NIL and x == self.nodes[y].right) {
            x = y;
            y = self.nodes[y].parent;
        }
        return y;
    }

    pub fn removeBySegId(self: *ActiveSegRbTree, seg_id: usize) void {
        const z = self.seg_to_node[seg_id];
        if (z == NIL) return;
        self.seg_to_node[seg_id] = NIL;
        self.count -= 1;

        var y = z;
        var y_orig_color = y_color: {
            break :y_color self.nodes[y].color;
        };
        var x: usize = NIL;
        var x_parent: usize = NIL;

        if (self.nodes[z].left == NIL) {
            x = self.nodes[z].right;
            x_parent = self.nodes[z].parent;
            self.transplant(z, x);
        } else if (self.nodes[z].right == NIL) {
            x = self.nodes[z].left;
            x_parent = self.nodes[z].parent;
            self.transplant(z, x);
        } else {
            y = self.minimum(self.nodes[z].right);
            y_orig_color = self.nodes[y].color;
            x = self.nodes[y].right;
            if (self.nodes[y].parent == z) {
                x_parent = y;
            } else {
                x_parent = self.nodes[y].parent;
                self.transplant(y, x);
                self.nodes[y].right = self.nodes[z].right;
                self.nodes[self.nodes[y].right].parent = y;
            }
            self.transplant(z, y);
            self.nodes[y].left = self.nodes[z].left;
            self.nodes[self.nodes[y].left].parent = y;
            self.nodes[y].color = self.nodes[z].color;
        }

        if (y_orig_color == .black) {
            self.deleteFixup(x, x_parent);
        }
    }

    fn deleteFixup(self: *ActiveSegRbTree, x_in: usize, xp_in: usize) void {
        var x = x_in;
        var xp = xp_in;
        while (x != self.root and self.nodeColor(x) == .black) {
            if (xp == NIL) break;
            if (x == self.nodes[xp].left) {
                var w = self.nodes[xp].right;
                if (w == NIL) break;
                if (self.nodeColor(w) == .red) {
                    self.nodes[w].color = .black;
                    self.nodes[xp].color = .red;
                    self.leftRotate(xp);
                    w = self.nodes[xp].right;
                    if (w == NIL) break;
                }
                if (self.nodeColor(self.nodes[w].left) == .black and self.nodeColor(self.nodes[w].right) == .black) {
                    self.nodes[w].color = .red;
                    x = xp;
                    xp = self.nodes[x].parent;
                } else {
                    if (self.nodeColor(self.nodes[w].right) == .black) {
                        if (self.nodes[w].left != NIL) self.nodes[self.nodes[w].left].color = .black;
                        self.nodes[w].color = .red;
                        self.rightRotate(w);
                        w = self.nodes[xp].right;
                        if (w == NIL) break;
                    }
                    self.nodes[w].color = self.nodes[xp].color;
                    self.nodes[xp].color = .black;
                    if (self.nodes[w].right != NIL) self.nodes[self.nodes[w].right].color = .black;
                    self.leftRotate(xp);
                    x = self.root;
                    break;
                }
            } else {
                var w = self.nodes[xp].left;
                if (w == NIL) break;
                if (self.nodeColor(w) == .red) {
                    self.nodes[w].color = .black;
                    self.nodes[xp].color = .red;
                    self.rightRotate(xp);
                    w = self.nodes[xp].left;
                    if (w == NIL) break;
                }
                if (self.nodeColor(self.nodes[w].right) == .black and self.nodeColor(self.nodes[w].left) == .black) {
                    self.nodes[w].color = .red;
                    x = xp;
                    xp = self.nodes[x].parent;
                } else {
                    if (self.nodeColor(self.nodes[w].left) == .black) {
                        if (self.nodes[w].right != NIL) self.nodes[self.nodes[w].right].color = .black;
                        self.nodes[w].color = .red;
                        self.leftRotate(w);
                        w = self.nodes[xp].left;
                        if (w == NIL) break;
                    }
                    self.nodes[w].color = self.nodes[xp].color;
                    self.nodes[xp].color = .black;
                    if (self.nodes[w].left != NIL) self.nodes[self.nodes[w].left].color = .black;
                    self.rightRotate(xp);
                    x = self.root;
                    break;
                }
            }
        }
        if (x != NIL) {
            self.nodes[x].color = .black;
        }
    }

    pub fn verifyRbInvariants(self: *const ActiveSegRbTree) bool {
        if (self.root == NIL) return self.count == 0;
        if (self.nodes[self.root].color != .black) return false;
        const bh = self.checkSubtree(self.root);
        return bh >= 0;
    }

    fn checkSubtree(self: *const ActiveSegRbTree, node: usize) i32 {
        if (node == NIL) return 1;
        const n = self.nodes[node];
        if (n.color == .red) {
            if (self.nodeColor(n.left) == .red or self.nodeColor(n.right) == .red) return -1;
        }
        const lbh = self.checkSubtree(n.left);
        const rbh = self.checkSubtree(n.right);
        if (lbh < 0 or rbh < 0 or lbh != rbh) return -1;
        return lbh + (if (n.color == .black) @as(i32, 1) else @as(i32, 0));
    }
};
