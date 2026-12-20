const ir = @import("ir.zig");

pub const DomTree = struct {
    idom: [ir.MAX_BLOCKS]i16 = @splat(-1),
    rpo_num: [ir.MAX_BLOCKS]i16 = @splat(-1),
    rpo_order: [ir.MAX_BLOCKS]u16 = @splat(0),
    rpo_len: u16 = 0,
    child_head: [ir.MAX_BLOCKS]i16 = @splat(-1),
    child_next: [ir.MAX_BLOCKS]i16 = @splat(-1),
    tin: [ir.MAX_BLOCKS]u16 = @splat(0),
    tout: [ir.MAX_BLOCKS]u16 = @splat(0),

    pub fn dominates(self: *const DomTree, a: u16, b: u16) bool {
        return self.tin[a] <= self.tin[b] and self.tout[b] <= self.tout[a];
    }

    fn intersect(self: *const DomTree, b1: i16, b2: i16) i16 {
        var f1 = b1;
        var f2 = b2;
        while (f1 != f2) {
            while (self.rpo_num[@intCast(f1)] > self.rpo_num[@intCast(f2)]) {
                f1 = self.idom[@intCast(f1)];
            }
            while (self.rpo_num[@intCast(f2)] > self.rpo_num[@intCast(f1)]) {
                f2 = self.idom[@intCast(f2)];
            }
        }
        return f1;
    }

    pub fn build(self: *DomTree, func: *const ir.Function) void {
        const n: usize = func.num_blocks;
        var visited: [ir.MAX_BLOCKS]bool = @splat(false);
        var po: [ir.MAX_BLOCKS]u16 = @splat(0);
        var po_len: u16 = 0;

        for (0..n) |i| {
            self.idom[i] = -1;
            self.rpo_num[i] = -1;
            self.child_head[i] = -1;
            self.child_next[i] = -1;
            self.tin[i] = 0;
            self.tout[i] = 0;
        }

        // Iterative DFS for post-order
        var stk_u: [ir.MAX_BLOCKS]u16 = @splat(0);
        var stk_s: [ir.MAX_BLOCKS]u8 = @splat(0);
        var sp: usize = 1;
        visited[0] = true;
        stk_u[0] = 0;
        stk_s[0] = 0;

        while (sp > 0) {
            const u = stk_u[sp - 1];
            const si = stk_s[sp - 1];
            const blk = &func.blocks[u];
            if (si >= blk.succ_cnt) {
                po[po_len] = u;
                po_len += 1;
                sp -= 1;
                continue;
            }
            stk_s[sp - 1] = si + 1;
            const v = blk.succs[si];
            if (!visited[v]) {
                visited[v] = true;
                stk_u[sp] = v;
                stk_s[sp] = 0;
                sp += 1;
            }
        }

        self.rpo_len = po_len;
        for (0..po_len) |i| {
            const b = po[po_len - 1 - i];
            self.rpo_order[i] = b;
            self.rpo_num[b] = @intCast(i);
        }

        self.idom[0] = 0;
        var changed = true;
        while (changed) {
            changed = false;
            for (1..po_len) |idx| {
                const b = self.rpo_order[idx];
                const blk = &func.blocks[b];
                var new_idom: i16 = -1;
                for (0..blk.pred_cnt) |pi| {
                    const p = blk.preds[pi];
                    if (self.rpo_num[p] >= 0 and self.idom[p] != -1) {
                        if (new_idom == -1) {
                            new_idom = @intCast(p);
                        } else {
                            new_idom = self.intersect(@intCast(p), new_idom);
                        }
                    }
                }
                if (new_idom != -1 and self.idom[b] != new_idom) {
                    self.idom[b] = new_idom;
                    changed = true;
                }
            }
        }

        // Build dom-tree child links in reverse RPO order so traversal visits earlier children first
        var idx_rev: usize = po_len;
        while (idx_rev > 1) {
            idx_rev -= 1;
            const w = self.rpo_order[idx_rev];
            const p = self.idom[w];
            if (p >= 0 and p != @as(i16, @intCast(w))) {
                const pu: usize = @intCast(p);
                self.child_next[w] = self.child_head[pu];
                self.child_head[pu] = @intCast(w);
            }
        }

        // Iterative Euler tour for O(1) dominance queries
        var timer: u16 = 1;
        var esp: usize = 1;
        var estk_u: [ir.MAX_BLOCKS]u16 = @splat(0);
        var estk_c: [ir.MAX_BLOCKS]i16 = @splat(0);
        estk_u[0] = 0;
        estk_c[0] = self.child_head[0];
        self.tin[0] = timer;
        timer += 1;

        while (esp > 0) {
            const u = estk_u[esp - 1];
            const c = estk_c[esp - 1];
            if (c < 0) {
                self.tout[u] = timer;
                timer += 1;
                esp -= 1;
                continue;
            }
            const cu: u16 = @intCast(c);
            estk_c[esp - 1] = self.child_next[cu];
            self.tin[cu] = timer;
            timer += 1;
            estk_u[esp] = cu;
            estk_c[esp] = self.child_head[cu];
            esp += 1;
        }
    }
};
