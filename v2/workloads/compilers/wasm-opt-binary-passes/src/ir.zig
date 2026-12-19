const std = @import("std");

pub const ExprId = u32;
pub const INVALID_EXPR: ExprId = std.math.maxInt(u32);

pub const ValType = enum(u8) {
    void_t = 0x40,
    i32 = 0x7f,
    i64 = 0x7e,
    f32 = 0x7d,
    f64 = 0x7c,
    v128 = 0x7b,

    pub fn fromByte(b: u8) !ValType {
        return switch (b) {
            0x40 => .void_t,
            0x7f => .i32,
            0x7e => .i64,
            0x7d => .f32,
            0x7c => .f64,
            0x7b => .v128,
            else => error.UnknownValType,
        };
    }
};

pub const UnaryOp = enum(u8) {
    i32_eqz = 0x45,
    i32_clz = 0x67,
    i32_ctz = 0x68,
    i32_popcnt = 0x69,
    i32_extend8_s = 0xc0,
    i32_extend16_s = 0xc1,
    f32_abs = 0x8b,
    f32_neg = 0x8c,
};

pub const BinaryOp = enum(u8) {
    i32_eq = 0x46,
    i32_ne = 0x47,
    i32_lt_s = 0x48,
    i32_gt_s = 0x4a,
    i32_add = 0x6a,
    i32_sub = 0x6b,
    i32_mul = 0x6c,
    i32_div_u = 0x6e,
    i32_and = 0x71,
    i32_or = 0x72,
    i32_xor = 0x73,
    i32_shl = 0x74,
    i32_shr_u = 0x76,
    f32_add = 0x92,
    f32_sub = 0x93,
    f32_mul = 0x94,
};

pub const SimdUnaryOp = enum(u32) {
    v128_not = 0x4d,
    i32x4_splat = 0x11,
    f32x4_splat = 0x13,
};

pub const SimdBinaryOp = enum(u32) {
    v128_and = 0x4e,
    v128_or = 0x50,
    v128_xor = 0x51,
    i8x16_swizzle = 0x0e,
    i32x4_add = 0xae,
    i32x4_sub = 0xb1,
    i32x4_mul = 0xb5,
    f32x4_add = 0xe4,
    f32x4_sub = 0xe5,
    f32x4_mul = 0xe6,
};

pub const Expr = union(enum) {
    nop: void,
    unreachable_op: void,
    block: struct {
        block_type: ValType,
        items: std.ArrayListUnmanaged(ExprId),
    },
    loop: struct {
        block_type: ValType,
        items: std.ArrayListUnmanaged(ExprId),
    },
    if_op: struct {
        block_type: ValType,
        cond: ExprId,
        then_body: ExprId,
        else_body: ExprId, // INVALID_EXPR if absent
    },
    br: u32,
    br_if: struct {
        depth: u32,
        cond: ExprId,
    },
    return_op: ExprId, // INVALID_EXPR if void return
    call: struct {
        func_idx: u32,
        args: std.ArrayListUnmanaged(ExprId),
        result_ty: ValType,
    },
    drop: ExprId,
    select: struct {
        cond: ExprId,
        if_true: ExprId,
        if_false: ExprId,
    },
    local_get: struct {
        idx: u32,
        ty: ValType,
    },
    local_set: struct {
        idx: u32,
        val: ExprId,
    },
    local_tee: struct {
        idx: u32,
        val: ExprId,
        ty: ValType,
    },
    global_get: struct {
        idx: u32,
        ty: ValType,
    },
    global_set: struct {
        idx: u32,
        val: ExprId,
    },
    load: struct {
        ty: ValType, // i32, f32, or v128
        align_log2: u32,
        offset: u32,
        addr: ExprId,
    },
    store: struct {
        ty: ValType, // i32, f32, or v128
        align_log2: u32,
        offset: u32,
        addr: ExprId,
        val: ExprId,
    },
    memory_copy: struct {
        dst: ExprId,
        src: ExprId,
        len: ExprId,
    },
    memory_fill: struct {
        dst: ExprId,
        val: ExprId,
        len: ExprId,
    },
    const_i32: i32,
    const_i64: i64,
    const_f32: f32,
    const_v128: [16]u8,
    unary: struct {
        op: UnaryOp,
        val: ExprId,
    },
    binary: struct {
        op: BinaryOp,
        lhs: ExprId,
        rhs: ExprId,
    },
    simd_unary: struct {
        op: SimdUnaryOp,
        val: ExprId,
    },
    simd_binary: struct {
        op: SimdBinaryOp,
        lhs: ExprId,
        rhs: ExprId,
    },
    simd_shuffle: struct {
        lanes: [16]u8,
        lhs: ExprId,
        rhs: ExprId,
    },
    simd_extract_i32: struct {
        lane: u8,
        val: ExprId,
    },
};

pub const FuncType = struct {
    params: std.ArrayListUnmanaged(ValType) = .empty,
    results: std.ArrayListUnmanaged(ValType) = .empty,
};

pub const GlobalDecl = struct {
    ty: ValType,
    mutable: bool,
    init_i32: i32,
};

pub const ExportDecl = struct {
    name: []const u8,
    kind: u8, // 0 = func, 2 = mem
    idx: u32,
};

pub const DataSeg = struct {
    offset: u32,
    bytes: []const u8,
};

pub const Function = struct {
    type_idx: u32,
    locals: std.ArrayListUnmanaged(ValType) = .empty, // non-param locals only
    arena: std.ArrayListUnmanaged(Expr) = .empty,
    body: ExprId = INVALID_EXPR,

    pub fn addExpr(self: *Function, alloc: std.mem.Allocator, e: Expr) !ExprId {
        const id: ExprId = @intCast(self.arena.items.len);
        try self.arena.append(alloc, e);
        return id;
    }

    pub fn get(self: *const Function, id: ExprId) *const Expr {
        return &self.arena.items[id];
    }

    pub fn getMut(self: *Function, id: ExprId) *Expr {
        return &self.arena.items[id];
    }

    pub fn localType(self: *const Function, mod: *const Module, idx: u32) ValType {
        const ft = &mod.types.items[self.type_idx];
        if (idx < ft.params.items.len) return ft.params.items[idx];
        const li = idx - @as(u32, @intCast(ft.params.items.len));
        if (li < self.locals.items.len) return self.locals.items[li];
        return .i32;
    }

    pub fn numParams(self: *const Function, mod: *const Module) u32 {
        return @intCast(mod.types.items[self.type_idx].params.items.len);
    }

    pub fn totalLocals(self: *const Function, mod: *const Module) u32 {
        return self.numParams(mod) + @as(u32, @intCast(self.locals.items.len));
    }

    pub fn exprType(self: *const Function, id: ExprId) ValType {
        if (id == INVALID_EXPR) return .void_t;
        return switch (self.arena.items[id]) {
            .nop, .unreachable_op, .br, .br_if, .return_op, .drop, .local_set, .global_set, .store, .memory_copy, .memory_fill => .void_t,
            .block => |b| b.block_type,
            .loop => |l| l.block_type,
            .if_op => |i| i.block_type,
            .call => |c| c.result_ty,
            .select => |s| self.exprType(s.if_true),
            .local_get => |g| g.ty,
            .local_tee => |t| t.ty,
            .global_get => |g| g.ty,
            .load => |l| l.ty,
            .const_i32 => .i32,
            .const_i64 => .i64,
            .const_f32 => .f32,
            .const_v128 => .v128,
            .unary => |u| switch (u.op) {
                .f32_abs, .f32_neg => .f32,
                else => .i32,
            },
            .binary => |b| switch (b.op) {
                .f32_add, .f32_sub, .f32_mul => .f32,
                else => .i32,
            },
            .simd_unary, .simd_binary, .simd_shuffle => .v128,
            .simd_extract_i32 => .i32,
        };
    }

    /// Returns true if an expression has no observable side effects (no stores, calls, traps, branches, sets).
    pub fn isPure(self: *const Function, id: ExprId) bool {
        if (id == INVALID_EXPR) return true;
        return switch (self.arena.items[id]) {
            .nop, .const_i32, .const_i64, .const_f32, .const_v128, .local_get, .global_get => true,
            .unary => |u| self.isPure(u.val),
            .binary => |b| b.op != .i32_div_u and self.isPure(b.lhs) and self.isPure(b.rhs),
            .simd_unary => |u| self.isPure(u.val),
            .simd_binary => |b| self.isPure(b.lhs) and self.isPure(b.rhs),
            .simd_shuffle => |s| self.isPure(s.lhs) and self.isPure(s.rhs),
            .simd_extract_i32 => |e| self.isPure(e.val),
            .select => |s| self.isPure(s.cond) and self.isPure(s.if_true) and self.isPure(s.if_false),
            .drop => |v| self.isPure(v),
            .block => |b| blk: {
                for (b.items.items) |it| {
                    if (!self.isPure(it)) break :blk false;
                }
                break :blk true;
            },
            else => false,
        };
    }
};

pub const Module = struct {
    types: std.ArrayListUnmanaged(FuncType) = .empty,
    funcs: std.ArrayListUnmanaged(Function) = .empty,
    has_memory: bool = false,
    mem_min_pages: u32 = 1,
    globals: std.ArrayListUnmanaged(GlobalDecl) = .empty,
    exports: std.ArrayListUnmanaged(ExportDecl) = .empty,
    data_segs: std.ArrayListUnmanaged(DataSeg) = .empty,
};
