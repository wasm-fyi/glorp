const std = @import("std");
const types = @import("types.zig");
const unify = @import("unify.zig");
const ast = @import("ast.zig");

pub const InferenceContext = struct {
    alloc: std.mem.Allocator,
    pool: types.TypePool,
    uf: unify.TVarTable,

    pub fn init(alloc: std.mem.Allocator) !InferenceContext {
        return .{
            .alloc = alloc,
            .pool = try types.TypePool.init(alloc),
            .uf = .{},
        };
    }

    fn generalize(self: *InferenceContext, env: ?*const ast.EnvFrame, ty: types.TypeId) !types.Scheme {
        var env_fv: std.AutoHashMapUnmanaged(u32, void) = .{};
        var cur = env;
        while (cur) |f| {
            // Compute free vars in scheme body minus scheme's own quantified vars
            var body_fv: std.AutoHashMapUnmanaged(u32, void) = .{};
            try self.uf.collectFreeVars(&self.pool, f.scheme.body, &body_fv, self.alloc);
            for (f.scheme.qvars) |qv| {
                _ = body_fv.remove(self.uf.find(qv));
            }
            var it = body_fv.keyIterator();
            while (it.next()) |k| {
                try env_fv.put(self.alloc, k.*, {});
            }
            cur = f.parent;
        }

        var ty_fv: std.AutoHashMapUnmanaged(u32, void) = .{};
        try self.uf.collectFreeVars(&self.pool, ty, &ty_fv, self.alloc);

        var qlist: std.ArrayListUnmanaged(u32) = .empty;
        var it = ty_fv.keyIterator();
        while (it.next()) |k| {
            if (!env_fv.contains(k.*)) {
                try qlist.append(self.alloc, k.*);
            }
        }
        return .{
            .qvars = try qlist.toOwnedSlice(self.alloc),
            .body = ty,
        };
    }

    fn instantiate(self: *InferenceContext, scheme: types.Scheme) !types.TypeId {
        if (scheme.qvars.len == 0) return scheme.body;
        var subst: std.AutoHashMapUnmanaged(u32, types.TypeId) = .{};
        for (scheme.qvars) |qv| {
            const fresh = try self.uf.freshVar(self.alloc, &self.pool);
            try subst.put(self.alloc, self.uf.find(qv), fresh);
        }
        return try self.uf.cloneWithSubst(&self.pool, scheme.body, &subst, self.alloc);
    }

    pub fn infer(self: *InferenceContext, arena: *const ast.ExprArena, eid: ast.ExprId, env: ?*const ast.EnvFrame) unify.InferError!types.TypeId {
        const node = arena.items.items[eid];
        switch (node) {
            .lit_int => return self.pool.int_id,
            .lit_bool => return self.pool.bool_id,
            .lit_unit => return self.pool.unit_id,
            .var_ref => |sym| {
                const sc = ast.envLookup(env, sym) orelse return error.UnboundVar;
                return try self.instantiate(sc);
            },
            .lam => |l| {
                const tv = try self.uf.freshVar(self.alloc, &self.pool);
                const frame = ast.EnvFrame{
                    .sym = l.param,
                    .scheme = .{ .qvars = &.{}, .body = tv },
                    .parent = env,
                };
                const ret_ty = try self.infer(arena, l.body, &frame);
                return try self.pool.mkArrow(self.alloc, tv, ret_ty);
            },
            .app => |ap| {
                const fn_ty = try self.infer(arena, ap.fn_e, env);
                const arg_ty = try self.infer(arena, ap.arg_e, env);
                const ret_tv = try self.uf.freshVar(self.alloc, &self.pool);
                const expected_fn = try self.pool.mkArrow(self.alloc, arg_ty, ret_tv);
                try self.uf.unify(&self.pool, fn_ty, expected_fn);
                return ret_tv;
            },
            .let_bind => |lb| {
                const val_ty = try self.infer(arena, lb.val, env);
                const scheme = try self.generalize(env, val_ty);
                const frame = ast.EnvFrame{
                    .sym = lb.sym,
                    .scheme = scheme,
                    .parent = env,
                };
                return try self.infer(arena, lb.body, &frame);
            },
            .let_rec => |lr| {
                const rec_tv = try self.uf.freshVar(self.alloc, &self.pool);
                const mono_frame = ast.EnvFrame{
                    .sym = lr.sym,
                    .scheme = .{ .qvars = &.{}, .body = rec_tv },
                    .parent = env,
                };
                const val_ty = try self.infer(arena, lr.val, &mono_frame);
                try self.uf.unify(&self.pool, rec_tv, val_ty);
                const gen_scheme = try self.generalize(env, val_ty);
                const poly_frame = ast.EnvFrame{
                    .sym = lr.sym,
                    .scheme = gen_scheme,
                    .parent = env,
                };
                return try self.infer(arena, lr.body, &poly_frame);
            },
            .if_expr => |ife| {
                const cty = try self.infer(arena, ife.cond, env);
                try self.uf.unify(&self.pool, cty, self.pool.bool_id);
                const tty = try self.infer(arena, ife.then_e, env);
                const ety = try self.infer(arena, ife.else_e, env);
                try self.uf.unify(&self.pool, tty, ety);
                return tty;
            },
            .binop => |bo| {
                const lty = try self.infer(arena, bo.lhs, env);
                const rty = try self.infer(arena, bo.rhs, env);
                try self.uf.unify(&self.pool, lty, self.pool.int_id);
                try self.uf.unify(&self.pool, rty, self.pool.int_id);
                return switch (bo.op) {
                    .add, .sub, .mul => self.pool.int_id,
                    .eq, .lt => self.pool.bool_id,
                };
            },
            .pair => |pr| {
                const fty = try self.infer(arena, pr.fst, env);
                const sty = try self.infer(arena, pr.snd, env);
                return try self.pool.mkPair(self.alloc, fty, sty);
            },
            .fst => |pe| {
                const pty = try self.infer(arena, pe, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                const b = try self.uf.freshVar(self.alloc, &self.pool);
                try self.uf.unify(&self.pool, pty, try self.pool.mkPair(self.alloc, a, b));
                return a;
            },
            .snd => |pe| {
                const pty = try self.infer(arena, pe, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                const b = try self.uf.freshVar(self.alloc, &self.pool);
                try self.uf.unify(&self.pool, pty, try self.pool.mkPair(self.alloc, a, b));
                return b;
            },
            .nil => {
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                return try self.pool.mkList(self.alloc, a);
            },
            .cons => |cs| {
                const hty = try self.infer(arena, cs.head, env);
                const tty = try self.infer(arena, cs.tail, env);
                try self.uf.unify(&self.pool, tty, try self.pool.mkList(self.alloc, hty));
                return tty;
            },
            .is_nil => |xs| {
                const xty = try self.infer(arena, xs, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                try self.uf.unify(&self.pool, xty, try self.pool.mkList(self.alloc, a));
                return self.pool.bool_id;
            },
            .head => |xs| {
                const xty = try self.infer(arena, xs, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                try self.uf.unify(&self.pool, xty, try self.pool.mkList(self.alloc, a));
                return a;
            },
            .tail => |xs| {
                const xty = try self.infer(arena, xs, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                const lty = try self.pool.mkList(self.alloc, a);
                try self.uf.unify(&self.pool, xty, lty);
                return lty;
            },
            .none => {
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                return try self.pool.mkOption(self.alloc, a);
            },
            .some => |x| {
                const xty = try self.infer(arena, x, env);
                return try self.pool.mkOption(self.alloc, xty);
            },
            .match_opt => |mo| {
                const sty = try self.infer(arena, mo.scrut, env);
                const a = try self.uf.freshVar(self.alloc, &self.pool);
                try self.uf.unify(&self.pool, sty, try self.pool.mkOption(self.alloc, a));
                const nty = try self.infer(arena, mo.none_e, env);
                const frame = ast.EnvFrame{
                    .sym = mo.some_sym,
                    .scheme = .{ .qvars = &.{}, .body = a },
                    .parent = env,
                };
                const smty = try self.infer(arena, mo.some_e, &frame);
                try self.uf.unify(&self.pool, nty, smty);
                return nty;
            },
        }
    }
};
