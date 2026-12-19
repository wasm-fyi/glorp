const std = @import("std");

pub const NONE: u32 = std.math.maxInt(u32);

pub const Node = struct {
    key: i64,
    vertex: u32,
    parent: u32,
    child: u32,
    sibling: u32,
    left: u32,
};

pub const HeapItem = struct {
    vertex: u32,
    key: i64,
};

pub const PairingHeap = struct {
    nodes: []Node,
    len: u32,
    root: u32,
    meld_ops: u64,
    decrease_ops: u64,

    pub fn init(alloc: std.mem.Allocator, capacity: usize) !PairingHeap {
        const nodes = try alloc.alloc(Node, capacity);
        return .{
            .nodes = nodes,
            .len = 0,
            .root = NONE,
            .meld_ops = 0,
            .decrease_ops = 0,
        };
    }

    pub inline fn isEmpty(self: *const PairingHeap) bool {
        return self.root == NONE;
    }

    fn meld(self: *PairingHeap, a: u32, b: u32) u32 {
        if (a == NONE) return b;
        if (b == NONE) return a;
        self.meld_ops += 1;
        if (self.nodes[a].key <= self.nodes[b].key) {
            self.nodes[b].parent = a;
            self.nodes[b].left = NONE;
            const c = self.nodes[a].child;
            self.nodes[b].sibling = c;
            if (c != NONE) {
                self.nodes[c].left = b;
            }
            self.nodes[a].child = b;
            self.nodes[a].parent = NONE;
            self.nodes[a].left = NONE;
            self.nodes[a].sibling = NONE;
            return a;
        } else {
            self.nodes[a].parent = b;
            self.nodes[a].left = NONE;
            const c = self.nodes[b].child;
            self.nodes[a].sibling = c;
            if (c != NONE) {
                self.nodes[c].left = a;
            }
            self.nodes[b].child = a;
            self.nodes[b].parent = NONE;
            self.nodes[b].left = NONE;
            self.nodes[b].sibling = NONE;
            return b;
        }
    }

    pub fn push(self: *PairingHeap, vertex: u32, key: i64) u32 {
        const id = self.len;
        self.len += 1;
        self.nodes[id] = .{
            .key = key,
            .vertex = vertex,
            .parent = NONE,
            .child = NONE,
            .sibling = NONE,
            .left = NONE,
        };
        self.root = self.meld(self.root, id);
        return id;
    }

    pub fn decreaseKey(self: *PairingHeap, id: u32, new_key: i64) void {
        if (new_key >= self.nodes[id].key) return;
        self.decrease_ops += 1;
        self.nodes[id].key = new_key;
        if (id == self.root) return;

        const p = self.nodes[id].parent;
        const l = self.nodes[id].left;
        const r = self.nodes[id].sibling;
        if (l != NONE) {
            self.nodes[l].sibling = r;
        } else if (p != NONE) {
            self.nodes[p].child = r;
        }
        if (r != NONE) {
            self.nodes[r].left = l;
        }
        self.nodes[id].parent = NONE;
        self.nodes[id].left = NONE;
        self.nodes[id].sibling = NONE;
        self.root = self.meld(self.root, id);
    }

    fn foldPairsTail(self: *PairingHeap, acc: u32, rest: u32) u32 {
        if (rest == NONE) return acc;
        const nxt = self.nodes[rest].sibling;
        self.nodes[rest].sibling = NONE;
        const new_acc = self.meld(acc, rest);
        return @call(.always_tail, foldPairsTail, .{ self, new_acc, nxt });
    }

    fn mergePairs(self: *PairingHeap, first_child: u32) u32 {
        var cur = first_child;
        var rev_head: u32 = NONE;
        while (cur != NONE) {
            const a = cur;
            const b = self.nodes[a].sibling;
            if (b == NONE) {
                self.nodes[a].parent = NONE;
                self.nodes[a].left = NONE;
                self.nodes[a].sibling = rev_head;
                rev_head = a;
                cur = NONE;
            } else {
                const nxt = self.nodes[b].sibling;
                self.nodes[a].parent = NONE;
                self.nodes[a].left = NONE;
                self.nodes[a].sibling = NONE;
                self.nodes[b].parent = NONE;
                self.nodes[b].left = NONE;
                self.nodes[b].sibling = NONE;
                const m = self.meld(a, b);
                self.nodes[m].sibling = rev_head;
                rev_head = m;
                cur = nxt;
            }
        }
        if (rev_head == NONE) return NONE;
        const acc = rev_head;
        const rest = self.nodes[rev_head].sibling;
        self.nodes[acc].sibling = NONE;
        return self.foldPairsTail(acc, rest);
    }

    pub fn popMin(self: *PairingHeap) HeapItem {
        const min_id = self.root;
        const out = HeapItem{
            .vertex = self.nodes[min_id].vertex,
            .key = self.nodes[min_id].key,
        };
        const fc = self.nodes[min_id].child;
        self.nodes[min_id].child = NONE;
        self.root = self.mergePairs(fc);
        return out;
    }
};
