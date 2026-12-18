const std = @import("std");
const types = @import("types.zig");

pub const ExprId = u32;

pub const BinOp = enum(u8) {
    add,
    sub,
    mul,
    eq,
    lt,
};

pub const Expr = union(enum) {
    var_ref: u32,
    lit_int: i64,
    lit_bool: bool,
    lit_unit: void,
    lam: struct { param: u32, body: ExprId },
    app: struct { fn_e: ExprId, arg_e: ExprId },
    let_bind: struct { sym: u32, val: ExprId, body: ExprId },
    let_rec: struct { sym: u32, val: ExprId, body: ExprId },
    if_expr: struct { cond: ExprId, then_e: ExprId, else_e: ExprId },
    binop: struct { op: BinOp, lhs: ExprId, rhs: ExprId },
    pair: struct { fst: ExprId, snd: ExprId },
    fst: ExprId,
    snd: ExprId,
    nil: void,
    cons: struct { head: ExprId, tail: ExprId },
    is_nil: ExprId,
    head: ExprId,
    tail: ExprId,
    none: void,
    some: ExprId,
    match_opt: struct { scrut: ExprId, none_e: ExprId, some_sym: u32, some_e: ExprId },
};

pub const ExprArena = struct {
    items: std.ArrayListUnmanaged(Expr) = .empty,

    pub fn add(self: *ExprArena, alloc: std.mem.Allocator, e: Expr) !ExprId {
        const id: ExprId = @intCast(self.items.items.len);
        try self.items.append(alloc, e);
        return id;
    }

    pub fn v(self: *ExprArena, alloc: std.mem.Allocator, sym: u32) !ExprId {
        return self.add(alloc, .{ .var_ref = sym });
    }
    pub fn i(self: *ExprArena, alloc: std.mem.Allocator, val: i64) !ExprId {
        return self.add(alloc, .{ .lit_int = val });
    }
    pub fn b(self: *ExprArena, alloc: std.mem.Allocator, val: bool) !ExprId {
        return self.add(alloc, .{ .lit_bool = val });
    }
    pub fn lam(self: *ExprArena, alloc: std.mem.Allocator, param: u32, body: ExprId) !ExprId {
        return self.add(alloc, .{ .lam = .{ .param = param, .body = body } });
    }
    pub fn app(self: *ExprArena, alloc: std.mem.Allocator, f: ExprId, x: ExprId) !ExprId {
        return self.add(alloc, .{ .app = .{ .fn_e = f, .arg_e = x } });
    }
    pub fn letBind(self: *ExprArena, alloc: std.mem.Allocator, sym: u32, val: ExprId, body: ExprId) !ExprId {
        return self.add(alloc, .{ .let_bind = .{ .sym = sym, .val = val, .body = body } });
    }
    pub fn letRec(self: *ExprArena, alloc: std.mem.Allocator, sym: u32, val: ExprId, body: ExprId) !ExprId {
        return self.add(alloc, .{ .let_rec = .{ .sym = sym, .val = val, .body = body } });
    }
    pub fn ifE(self: *ExprArena, alloc: std.mem.Allocator, c: ExprId, t: ExprId, e: ExprId) !ExprId {
        return self.add(alloc, .{ .if_expr = .{ .cond = c, .then_e = t, .else_e = e } });
    }
    pub fn bin(self: *ExprArena, alloc: std.mem.Allocator, op: BinOp, l: ExprId, r: ExprId) !ExprId {
        return self.add(alloc, .{ .binop = .{ .op = op, .lhs = l, .rhs = r } });
    }
    pub fn pair(self: *ExprArena, alloc: std.mem.Allocator, l: ExprId, r: ExprId) !ExprId {
        return self.add(alloc, .{ .pair = .{ .fst = l, .snd = r } });
    }
};

pub const EnvFrame = struct {
    sym: u32,
    scheme: types.Scheme,
    parent: ?*const EnvFrame,
};

pub fn envLookup(env: ?*const EnvFrame, sym: u32) ?types.Scheme {
    var cur = env;
    while (cur) |f| {
        if (f.sym == sym) return f.scheme;
        cur = f.parent;
    }
    return null;
}
