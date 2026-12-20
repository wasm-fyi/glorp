const std = @import("std");
const types = @import("types.zig");

pub const InferError = error{
    OccursCheck,
    TypeMismatch,
    UnboundVar,
    OutOfMemory,
};

pub const TVarTable = struct {
    parent: std.ArrayListUnmanaged(u32) = .empty,
    bound: std.ArrayListUnmanaged(?types.TypeId) = .empty,

    pub fn freshVar(self: *TVarTable, alloc: std.mem.Allocator, pool: *types.TypePool) !types.TypeId {
        const vid: u32 = @intCast(self.parent.items.len);
        try self.parent.append(alloc, vid);
        try self.bound.append(alloc, null);
        return try pool.mkVar(alloc, vid);
    }

    pub fn find(self: *TVarTable, v: u32) u32 {
        var root = v;
        while (self.parent.items[root] != root) {
            root = self.parent.items[root];
        }
        var cur = v;
        while (cur != root) {
            const nxt = self.parent.items[cur];
            self.parent.items[cur] = root;
            cur = nxt;
        }
        return root;
    }

    pub fn resolve(self: *TVarTable, pool: *const types.TypePool, tid: types.TypeId) types.TypeId {
        var cur = tid;
        while (true) {
            switch (pool.nodes.items[cur]) {
                .t_var => |vid| {
                    const r = self.find(vid);
                    if (self.bound.items[r]) |b| {
                        cur = b;
                    } else {
                        return cur;
                    }
                },
                else => return cur,
            }
        }
    }

    pub fn occursIn(self: *TVarTable, pool: *const types.TypePool, target_root: u32, tid: types.TypeId) bool {
        const r = self.resolve(pool, tid);
        return switch (pool.nodes.items[r]) {
            .t_int, .t_bool, .t_unit => false,
            .t_var => |vid| self.find(vid) == target_root,
            .t_arrow => |ar| self.occursIn(pool, target_root, ar.param) or self.occursIn(pool, target_root, ar.ret),
            .t_pair => |pr| self.occursIn(pool, target_root, pr.fst) or self.occursIn(pool, target_root, pr.snd),
            .t_list => |el| self.occursIn(pool, target_root, el),
            .t_option => |el| self.occursIn(pool, target_root, el),
        };
    }

    pub fn unify(self: *TVarTable, pool: *const types.TypePool, a_in: types.TypeId, b_in: types.TypeId) InferError!void {
        const a = self.resolve(pool, a_in);
        const b = self.resolve(pool, b_in);
        if (a == b) return;

        const na = pool.nodes.items[a];
        const nb = pool.nodes.items[b];

        switch (na) {
            .t_var => |va| {
                const ra = self.find(va);
                switch (nb) {
                    .t_var => |vb| {
                        const rb = self.find(vb);
                        if (ra == rb) return;
                        self.parent.items[rb] = ra;
                        return;
                    },
                    else => {
                        if (self.occursIn(pool, ra, b)) return error.OccursCheck;
                        self.bound.items[ra] = b;
                        return;
                    },
                }
            },
            else => {},
        }

        switch (nb) {
            .t_var => |vb| {
                const rb = self.find(vb);
                if (self.occursIn(pool, rb, a)) return error.OccursCheck;
                self.bound.items[rb] = a;
                return;
            },
            else => {},
        }

        switch (na) {
            .t_int => if (nb != .t_int) return error.TypeMismatch,
            .t_bool => if (nb != .t_bool) return error.TypeMismatch,
            .t_unit => if (nb != .t_unit) return error.TypeMismatch,
            .t_arrow => |aa| {
                if (nb != .t_arrow) return error.TypeMismatch;
                try self.unify(pool, aa.param, nb.t_arrow.param);
                try self.unify(pool, aa.ret, nb.t_arrow.ret);
            },
            .t_pair => |pa| {
                if (nb != .t_pair) return error.TypeMismatch;
                try self.unify(pool, pa.fst, nb.t_pair.fst);
                try self.unify(pool, pa.snd, nb.t_pair.snd);
            },
            .t_list => |la| {
                if (nb != .t_list) return error.TypeMismatch;
                try self.unify(pool, la, nb.t_list);
            },
            .t_option => |oa| {
                if (nb != .t_option) return error.TypeMismatch;
                try self.unify(pool, oa, nb.t_option);
            },
            .t_var => unreachable,
        }
    }

    pub fn collectFreeVars(
        self: *TVarTable,
        pool: *const types.TypePool,
        tid: types.TypeId,
        out: *std.AutoHashMapUnmanaged(u32, void),
        alloc: std.mem.Allocator,
    ) !void {
        const r = self.resolve(pool, tid);
        switch (pool.nodes.items[r]) {
            .t_int, .t_bool, .t_unit => {},
            .t_var => |vid| {
                try out.put(alloc, self.find(vid), {});
            },
            .t_arrow => |ar| {
                try self.collectFreeVars(pool, ar.param, out, alloc);
                try self.collectFreeVars(pool, ar.ret, out, alloc);
            },
            .t_pair => |pr| {
                try self.collectFreeVars(pool, pr.fst, out, alloc);
                try self.collectFreeVars(pool, pr.snd, out, alloc);
            },
            .t_list => |el| try self.collectFreeVars(pool, el, out, alloc),
            .t_option => |el| try self.collectFreeVars(pool, el, out, alloc),
        }
    }

    pub fn cloneWithSubst(
        self: *TVarTable,
        pool: *types.TypePool,
        tid: types.TypeId,
        subst: *const std.AutoHashMapUnmanaged(u32, types.TypeId),
        alloc: std.mem.Allocator,
    ) !types.TypeId {
        const r = self.resolve(pool, tid);
        switch (pool.nodes.items[r]) {
            .t_int => return pool.int_id,
            .t_bool => return pool.bool_id,
            .t_unit => return pool.unit_id,
            .t_var => |vid| {
                const root = self.find(vid);
                if (subst.get(root)) |rep| return rep;
                return r;
            },
            .t_arrow => |ar| {
                const p = try self.cloneWithSubst(pool, ar.param, subst, alloc);
                const ret = try self.cloneWithSubst(pool, ar.ret, subst, alloc);
                return try pool.mkArrow(alloc, p, ret);
            },
            .t_pair => |pr| {
                const f = try self.cloneWithSubst(pool, pr.fst, subst, alloc);
                const s = try self.cloneWithSubst(pool, pr.snd, subst, alloc);
                return try pool.mkPair(alloc, f, s);
            },
            .t_list => |el| {
                const e = try self.cloneWithSubst(pool, el, subst, alloc);
                return try pool.mkList(alloc, e);
            },
            .t_option => |el| {
                const e = try self.cloneWithSubst(pool, el, subst, alloc);
                return try pool.mkOption(alloc, e);
            },
        }
    }

    pub fn canonicalHash(
        self: *TVarTable,
        pool: *const types.TypePool,
        tid: types.TypeId,
        renaming: *std.AutoHashMapUnmanaged(u32, u32),
        next_canon: *u32,
        alloc: std.mem.Allocator,
        h_in: u64,
    ) !u64 {
        var h = h_in;
        const r = self.resolve(pool, tid);
        const tag: u64 = @intFromEnum(pool.nodes.items[r]);
        h = (h ^ (tag +% 1)) *% 1099511628211;
        switch (pool.nodes.items[r]) {
            .t_int, .t_bool, .t_unit => {},
            .t_var => |vid| {
                const root = self.find(vid);
                const cid = if (renaming.get(root)) |c| c else blk: {
                    const c = next_canon.*;
                    next_canon.* += 1;
                    try renaming.put(alloc, root, c);
                    break :blk c;
                };
                h = (h ^ cid) *% 1099511628211;
            },
            .t_arrow => |ar| {
                h = try self.canonicalHash(pool, ar.param, renaming, next_canon, alloc, h);
                h = try self.canonicalHash(pool, ar.ret, renaming, next_canon, alloc, h);
            },
            .t_pair => |pr| {
                h = try self.canonicalHash(pool, pr.fst, renaming, next_canon, alloc, h);
                h = try self.canonicalHash(pool, pr.snd, renaming, next_canon, alloc, h);
            },
            .t_list => |el| {
                h = try self.canonicalHash(pool, el, renaming, next_canon, alloc, h);
            },
            .t_option => |el| {
                h = try self.canonicalHash(pool, el, renaming, next_canon, alloc, h);
            },
        }
        return h;
    }
};
