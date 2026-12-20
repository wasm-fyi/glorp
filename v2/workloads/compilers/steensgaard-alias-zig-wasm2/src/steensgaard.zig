const std = @import("std");

pub const NONE: u32 = std.math.maxInt(u32);

pub const LambdaSig = struct {
    arg0: u32,
    arg1: u32,
    ret: u32,
};

pub const EcrNode = struct {
    parent: u32,
    rank: u8,
    tau: u32,
    lambda: u32,
    pending: std.ArrayListUnmanaged(u32) = .empty,
};

pub const StmtKind = enum(u8) {
    addr_of, // dst = &obj
    assign, // dst = src
    load, // dst = *ptr
    store, // *ptr = src
    alloc, // dst = alloc(site)
    func_addr, // dst = &func(fn_id)
    call_indirect, // ret = (*fn_ptr)(arg0, arg1)
};

pub const Stmt = struct {
    kind: StmtKind,
    a: u32,
    b: u32,
    c: u32 = 0,
    d: u32 = 0,
};

const JoinPair = struct {
    e1: u32,
    e2: u32,
};

pub const Steensgaard = struct {
    alloc: std.mem.Allocator,
    nodes: std.ArrayListUnmanaged(EcrNode) = .empty,
    lambdas: std.ArrayListUnmanaged(LambdaSig) = .empty,
    var_ecrs: std.ArrayListUnmanaged(u32) = .empty,
    func_ecrs: std.ArrayListUnmanaged(u32) = .empty,
    join_queue: std.ArrayListUnmanaged(JoinPair) = .empty,
    pending_count: u64 = 0,
    join_ops: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, num_vars: u32, num_funcs: u32) !Steensgaard {
        var self = Steensgaard{ .alloc = allocator };
        try self.nodes.ensureTotalCapacity(allocator, num_vars + num_funcs * 4 + 64);
        try self.var_ecrs.ensureTotalCapacity(allocator, num_vars);
        for (0..num_vars) |_| {
            const id = try self.newEcr();
            try self.var_ecrs.append(allocator, id);
        }
        try self.func_ecrs.ensureTotalCapacity(allocator, num_funcs);
        for (0..num_funcs) |_| {
            const p0 = try self.newEcr();
            const p1 = try self.newEcr();
            const r = try self.newEcr();
            const lid: u32 = @intCast(self.lambdas.items.len);
            try self.lambdas.append(allocator, .{ .arg0 = p0, .arg1 = p1, .ret = r });
            const fn_ecr = try self.newEcr();
            self.nodes.items[fn_ecr].lambda = lid;
            try self.func_ecrs.append(allocator, fn_ecr);
        }
        return self;
    }

    pub fn newEcr(self: *Steensgaard) !u32 {
        const id: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.alloc, .{
            .parent = id,
            .rank = 0,
            .tau = NONE,
            .lambda = NONE,
        });
        return id;
    }

    pub fn find(self: *Steensgaard, x: u32) u32 {
        var root = x;
        while (self.nodes.items[root].parent != root) {
            root = self.nodes.items[root].parent;
        }
        var cur = x;
        while (cur != root) {
            const next = self.nodes.items[cur].parent;
            self.nodes.items[cur].parent = root;
            cur = next;
        }
        return root;
    }

    fn isBottom(self: *const Steensgaard, r: u32) bool {
        const n = &self.nodes.items[r];
        return n.tau == NONE and n.lambda == NONE;
    }

    pub fn cjoin(self: *Steensgaard, e1_in: u32, e2_in: u32) !void {
        const e1 = self.find(e1_in);
        const e2 = self.find(e2_in);
        if (e1 == e2) return;
        if (self.isBottom(e2)) {
            try self.nodes.items[e2].pending.append(self.alloc, e1);
            self.pending_count += 1;
        } else {
            try self.join(e1, e2);
        }
    }

    fn drainPending(self: *Steensgaard, e: u32) !void {
        const len = self.nodes.items[e].pending.items.len;
        if (len == 0) return;
        const r = self.find(e);
        var i: usize = 0;
        while (i < len) : (i += 1) {
            const p = self.nodes.items[e].pending.items[i];
            try self.join_queue.append(self.alloc, .{ .e1 = p, .e2 = r });
        }
        self.nodes.items[e].pending.items.len = 0;
        const first = self.join_queue.pop().?;
        try self.join(first.e1, first.e2);
    }

    pub fn join(self: *Steensgaard, a_in: u32, b_in: u32) !void {
        try self.join_queue.append(self.alloc, .{ .e1 = a_in, .e2 = b_in });
        while (self.join_queue.items.len > 0) {
            const pair = self.join_queue.pop().?;
            const r1 = self.find(pair.e1);
            const r2 = self.find(pair.e2);
            if (r1 == r2) continue;

            self.join_ops += 1;
            const n1 = self.nodes.items[r1];
            const n2 = self.nodes.items[r2];

            // Union by rank
            var rep = r1;
            var sub = r2;
            if (n1.rank < n2.rank) {
                rep = r2;
                sub = r1;
            } else if (n1.rank == n2.rank) {
                self.nodes.items[rep].rank += 1;
            }
            self.nodes.items[sub].parent = rep;

            const t1 = n1.tau;
            const t2 = n2.tau;
            const l1 = n1.lambda;
            const l2 = n2.lambda;

            // Merge tau
            if (t1 != NONE and t2 != NONE) {
                self.nodes.items[rep].tau = t1;
                if (self.find(t1) != self.find(t2)) {
                    try self.join_queue.append(self.alloc, .{ .e1 = t1, .e2 = t2 });
                }
            } else if (t1 != NONE) {
                self.nodes.items[rep].tau = t1;
            } else {
                self.nodes.items[rep].tau = t2;
            }

            // Merge lambda
            if (l1 != NONE and l2 != NONE) {
                self.nodes.items[rep].lambda = l1;
                const s1 = self.lambdas.items[l1];
                const s2 = self.lambdas.items[l2];
                try self.join_queue.append(self.alloc, .{ .e1 = s1.arg0, .e2 = s2.arg0 });
                try self.join_queue.append(self.alloc, .{ .e1 = s1.arg1, .e2 = s2.arg1 });
                try self.join_queue.append(self.alloc, .{ .e1 = s1.ret, .e2 = s2.ret });
            } else if (l1 != NONE) {
                self.nodes.items[rep].lambda = l1;
            } else {
                self.nodes.items[rep].lambda = l2;
            }

            // Handle pending lists: if rep was bottom and became non-bottom, drain both;
            // if both were bottom, move sub.pending into rep.pending.
            const rep_now_bot = self.isBottom(rep);
            if (!rep_now_bot) {
                // Drain pending from both r1 and r2
                var idx: usize = 0;
                while (idx < self.nodes.items[r1].pending.items.len) : (idx += 1) {
                    const p = self.nodes.items[r1].pending.items[idx];
                    try self.join_queue.append(self.alloc, .{ .e1 = p, .e2 = rep });
                }
                self.nodes.items[r1].pending.items.len = 0;

                idx = 0;
                while (idx < self.nodes.items[r2].pending.items.len) : (idx += 1) {
                    const p = self.nodes.items[r2].pending.items[idx];
                    try self.join_queue.append(self.alloc, .{ .e1 = p, .e2 = rep });
                }
                self.nodes.items[r2].pending.items.len = 0;
            } else {
                // rep is still bottom -> append sub's pending onto rep
                if (self.nodes.items[sub].pending.items.len > 0) {
                    try self.nodes.items[rep].pending.appendSlice(self.alloc, self.nodes.items[sub].pending.items);
                    self.nodes.items[sub].pending.items.len = 0;
                }
            }
        }
    }

    fn ensureDeref(self: *Steensgaard, ptr_ecr_in: u32) !u32 {
        const r = self.find(ptr_ecr_in);
        if (self.nodes.items[r].tau != NONE) {
            return self.find(self.nodes.items[r].tau);
        }
        const fresh = try self.newEcr();
        const r2 = self.find(ptr_ecr_in);
        const was_bot = self.isBottom(r2);
        self.nodes.items[r2].tau = fresh;
        if (was_bot) {
            try self.drainPending(r2);
        }
        return self.find(fresh);
    }

    pub fn processStmt(self: *Steensgaard, s: Stmt) !void {
        switch (s.kind) {
            .addr_of => {
                const ex = self.find(self.var_ecrs.items[s.a]);
                const ey = self.find(self.var_ecrs.items[s.b]);
                if (self.nodes.items[ex].tau == NONE) {
                    const was_bot = self.isBottom(ex);
                    self.nodes.items[ex].tau = ey;
                    if (was_bot) try self.drainPending(ex);
                } else {
                    try self.join(self.nodes.items[ex].tau, ey);
                }
            },
            .assign => {
                const ex = self.var_ecrs.items[s.a];
                const ey = self.var_ecrs.items[s.b];
                try self.cjoin(ex, ey);
            },
            .load => {
                const ex = self.var_ecrs.items[s.a];
                const ey = self.var_ecrs.items[s.b];
                const target = try self.ensureDeref(ey);
                try self.cjoin(ex, target);
            },
            .store => {
                const ex = self.var_ecrs.items[s.a];
                const ey = self.var_ecrs.items[s.b];
                const target = try self.ensureDeref(ex);
                try self.cjoin(target, ey);
            },
            .alloc => {
                const ex = self.find(self.var_ecrs.items[s.a]);
                const heap_obj = try self.newEcr();
                const ex2 = self.find(ex);
                if (self.nodes.items[ex2].tau == NONE) {
                    const was_bot = self.isBottom(ex2);
                    self.nodes.items[ex2].tau = heap_obj;
                    if (was_bot) try self.drainPending(ex2);
                } else {
                    try self.join(self.nodes.items[ex2].tau, heap_obj);
                }
            },
            .func_addr => {
                const ex = self.find(self.var_ecrs.items[s.a]);
                const fn_ecr = self.find(self.func_ecrs.items[s.b]);
                if (self.nodes.items[ex].tau == NONE) {
                    const was_bot = self.isBottom(ex);
                    self.nodes.items[ex].tau = fn_ecr;
                    if (was_bot) try self.drainPending(ex);
                } else {
                    try self.join(self.nodes.items[ex].tau, fn_ecr);
                }
            },
            .call_indirect => {
                // a = (*b)(c, d)
                const fn_target = try self.ensureDeref(self.var_ecrs.items[s.b]);
                const r_fn = self.find(fn_target);
                if (self.nodes.items[r_fn].lambda == NONE) {
                    const p0 = try self.newEcr();
                    const p1 = try self.newEcr();
                    const rt = try self.newEcr();
                    const lid: u32 = @intCast(self.lambdas.items.len);
                    try self.lambdas.append(self.alloc, .{ .arg0 = p0, .arg1 = p1, .ret = rt });
                    const r_fn2 = self.find(r_fn);
                    const was_bot = self.isBottom(r_fn2);
                    self.nodes.items[r_fn2].lambda = lid;
                    if (was_bot) try self.drainPending(r_fn2);
                }
                const lid = self.nodes.items[self.find(r_fn)].lambda;
                const sig = self.lambdas.items[lid];
                try self.cjoin(sig.arg0, self.var_ecrs.items[s.c]);
                try self.cjoin(sig.arg1, self.var_ecrs.items[s.d]);
                try self.cjoin(self.var_ecrs.items[s.a], sig.ret);
            },
        }
    }

    pub fn pointsToRep(self: *Steensgaard, v: u32) u32 {
        const r = self.find(self.var_ecrs.items[v]);
        if (self.nodes.items[r].tau == NONE) return NONE;
        return self.find(self.nodes.items[r].tau);
    }

    pub fn mayAlias(self: *Steensgaard, v1: u32, v2: u32) bool {
        const p1 = self.pointsToRep(v1);
        const p2 = self.pointsToRep(v2);
        return p1 != NONE and p1 == p2;
    }

    pub fn countDistinctClasses(self: *Steensgaard) u32 {
        var count: u32 = 0;
        for (0..self.nodes.items.len) |i| {
            if (self.nodes.items[i].parent == @as(u32, @intCast(i))) {
                count += 1;
            }
        }
        return count;
    }
};
