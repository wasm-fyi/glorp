const std = @import("std");

pub const INVALID_POS: u32 = std.math.maxInt(u32);

/// Indexed 4-ary min-heap supporting O(1) vertex lookup and O(log_4 V) decrease-key
/// with tail-recursive sift-up and sift-down (exercises Wasm 3.0 `return_call`).
pub const Indexed4AryHeap = struct {
    keys: []u64,
    verts: []u32,
    pos: []u32,
    len: u32,

    pub fn init(alloc: std.mem.Allocator, n: u32) !Indexed4AryHeap {
        const keys = try alloc.alloc(u64, n);
        const verts = try alloc.alloc(u32, n);
        const pos = try alloc.alloc(u32, n);
        @memset(pos, INVALID_POS);
        return .{
            .keys = keys,
            .verts = verts,
            .pos = pos,
            .len = 0,
        };
    }

    inline fn swapSlots(self: *Indexed4AryHeap, i: u32, j: u32) void {
        const ki = self.keys[i];
        const vi = self.verts[i];
        const kj = self.keys[j];
        const vj = self.verts[j];
        self.keys[i] = kj;
        self.verts[i] = vj;
        self.pos[vj] = i;
        self.keys[j] = ki;
        self.verts[j] = vi;
        self.pos[vi] = j;
    }

    fn siftUpTail(self: *Indexed4AryHeap, idx: u32) void {
        if (idx == 0) return;
        const parent = (idx - 1) >> 2;
        if (self.keys[idx] < self.keys[parent]) {
            self.swapSlots(idx, parent);
            return @call(.always_tail, siftUpTail, .{ self, parent });
        }
    }

    fn siftDownTail(self: *Indexed4AryHeap, idx: u32) void {
        const c0 = (idx << 2) + 1;
        if (c0 >= self.len) return;

        var best = idx;
        var best_k = self.keys[idx];
        const end = @min(c0 + 4, self.len);
        var c = c0;
        while (c < end) : (c += 1) {
            if (self.keys[c] < best_k) {
                best_k = self.keys[c];
                best = c;
            }
        }
        if (best != idx) {
            self.swapSlots(idx, best);
            return @call(.always_tail, siftDownTail, .{ self, best });
        }
    }

    pub fn pushOrDecreaseKey(self: *Indexed4AryHeap, v: u32, key: u64) void {
        const p = self.pos[v];
        if (p == INVALID_POS) {
            const idx = self.len;
            self.len += 1;
            self.keys[idx] = key;
            self.verts[idx] = v;
            self.pos[v] = idx;
            self.siftUpTail(idx);
        } else if (key < self.keys[p]) {
            self.keys[p] = key;
            self.siftUpTail(p);
        }
    }

    pub fn popMin(self: *Indexed4AryHeap) ?struct { v: u32, key: u64 } {
        if (self.len == 0) return null;
        const min_v = self.verts[0];
        const min_k = self.keys[0];
        self.pos[min_v] = INVALID_POS;
        self.len -= 1;
        if (self.len > 0) {
            const last_v = self.verts[self.len];
            self.keys[0] = self.keys[self.len];
            self.verts[0] = last_v;
            self.pos[last_v] = 0;
            self.siftDownTail(0);
        }
        return .{ .v = min_v, .key = min_k };
    }
};

/// Indexed Fibonacci Heap with cascading cuts and degree consolidation
/// for amortized O(1) decrease-key cross-verification.
pub const FibHeap = struct {
    const NIL: u32 = std.math.maxInt(u32);

    const Node = struct {
        key: u64,
        parent: u32,
        child: u32,
        left: u32,
        right: u32,
        degree: u16,
        mark: bool,
        in_heap: bool,
    };

    nodes: []Node,
    min_root: u32,
    count: u32,

    pub fn init(alloc: std.mem.Allocator, n: u32) !FibHeap {
        const nodes = try alloc.alloc(Node, n);
        for (nodes) |*nd| {
            nd.* = .{
                .key = std.math.maxInt(u64),
                .parent = NIL,
                .child = NIL,
                .left = NIL,
                .right = NIL,
                .degree = 0,
                .mark = false,
                .in_heap = false,
            };
        }
        return .{ .nodes = nodes, .min_root = NIL, .count = 0 };
    }

    fn insertRoot(self: *FibHeap, x: u32) void {
        self.nodes[x].parent = NIL;
        if (self.min_root == NIL) {
            self.nodes[x].left = x;
            self.nodes[x].right = x;
            self.min_root = x;
        } else {
            const mr = self.min_root;
            const l = self.nodes[mr].left;
            self.nodes[x].left = l;
            self.nodes[x].right = mr;
            self.nodes[l].right = x;
            self.nodes[mr].left = x;
            if (self.nodes[x].key < self.nodes[mr].key) {
                self.min_root = x;
            }
        }
    }

    fn removeFromList(self: *FibHeap, x: u32) void {
        const l = self.nodes[x].left;
        const r = self.nodes[x].right;
        self.nodes[l].right = r;
        self.nodes[r].left = l;
    }

    fn linkChild(self: *FibHeap, y: u32, x: u32) void {
        self.removeFromList(y);
        self.nodes[y].parent = x;
        self.nodes[y].mark = false;
        const ch = self.nodes[x].child;
        if (ch == NIL) {
            self.nodes[y].left = y;
            self.nodes[y].right = y;
            self.nodes[x].child = y;
        } else {
            const l = self.nodes[ch].left;
            self.nodes[y].left = l;
            self.nodes[y].right = ch;
            self.nodes[l].right = y;
            self.nodes[ch].left = y;
        }
        self.nodes[x].degree += 1;
    }

    fn cut(self: *FibHeap, x: u32, y: u32) void {
        if (self.nodes[x].right == x) {
            self.nodes[y].child = NIL;
        } else {
            if (self.nodes[y].child == x) {
                self.nodes[y].child = self.nodes[x].right;
            }
            self.removeFromList(x);
        }
        self.nodes[y].degree -= 1;
        self.nodes[x].mark = false;
        self.insertRoot(x);
    }

    fn cascadingCutTail(self: *FibHeap, y: u32) void {
        const z = self.nodes[y].parent;
        if (z == NIL) return;
        if (!self.nodes[y].mark) {
            self.nodes[y].mark = true;
        } else {
            self.cut(y, z);
            return @call(.always_tail, cascadingCutTail, .{ self, z });
        }
    }

    pub fn pushOrDecreaseKey(self: *FibHeap, v: u32, key: u64) void {
        if (!self.nodes[v].in_heap) {
            self.nodes[v].key = key;
            self.nodes[v].degree = 0;
            self.nodes[v].mark = false;
            self.nodes[v].child = NIL;
            self.nodes[v].in_heap = true;
            self.insertRoot(v);
            self.count += 1;
        } else if (key < self.nodes[v].key) {
            self.nodes[v].key = key;
            const y = self.nodes[v].parent;
            if (y != NIL and self.nodes[v].key < self.nodes[y].key) {
                self.cut(v, y);
                self.cascadingCutTail(y);
            }
            if (self.nodes[v].key < self.nodes[self.min_root].key) {
                self.min_root = v;
            }
        }
    }

    pub fn popMin(self: *FibHeap) ?struct { v: u32, key: u64 } {
        const z = self.min_root;
        if (z == NIL) return null;
        const z_key = self.nodes[z].key;

        // Promote all children of z into root list
        if (self.nodes[z].child != NIL) {
            const first = self.nodes[z].child;
            var cur = first;
            while (true) {
                const nxt = self.nodes[cur].right;
                self.insertRoot(cur);
                if (nxt == first) break;
                cur = nxt;
            }
            self.nodes[z].child = NIL;
        }

        const next_root = self.nodes[z].right;
        self.removeFromList(z);
        self.nodes[z].in_heap = false;
        self.nodes[z].parent = NIL;
        self.count -= 1;

        if (next_root == z) {
            self.min_root = NIL;
        } else {
            self.min_root = next_root;
            self.consolidate();
        }
        return .{ .v = z, .key = z_key };
    }

    fn consolidate(self: *FibHeap) void {
        var aux: [64]u32 = @splat(NIL);
        // Collect root ring iteratively:
        const start = self.min_root;
        var cur = start;
        var r_len: usize = 0;
        var ring_nodes: [4096]u32 = undefined;
        while (true) {
            if (r_len < ring_nodes.len) {
                ring_nodes[r_len] = cur;
                r_len += 1;
            }
            cur = self.nodes[cur].right;
            if (cur == start) break;
        }

        for (ring_nodes[0..r_len]) |w0| {
            var x = w0;
            var d = self.nodes[x].degree;
            while (aux[d] != NIL) {
                var y = aux[d];
                if (self.nodes[x].key > self.nodes[y].key) {
                    const tmp = x;
                    x = y;
                    y = tmp;
                }
                self.linkChild(y, x);
                aux[d] = NIL;
                d += 1;
            }
            aux[d] = x;
        }

        self.min_root = NIL;
        for (aux) |a| {
            if (a != NIL) {
                self.insertRoot(a);
            }
        }
    }
};
