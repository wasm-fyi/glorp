const std = @import("std");

pub const NONE: u32 = 0;

pub const VarKind = enum(u8) {
    v_var = 0,
    v_let = 1,
    v_const = 2,
};

pub const MethodKind = enum(u8) {
    method = 0,
    getter = 1,
    setter = 2,
    ctor = 3,
};

pub const NodeKind = enum(u8) {
    empty = 0,
    program,
    block_stmt,
    empty_stmt,
    expr_stmt,
    var_decl,
    var_declarator,
    func_decl,
    func_expr,
    arrow_func,
    class_decl,
    class_expr,
    class_method,
    class_field,
    if_stmt,
    for_stmt,
    for_in_stmt,
    for_of_stmt,
    while_stmt,
    do_while_stmt,
    switch_stmt,
    switch_case,
    try_stmt,
    catch_clause,
    throw_stmt,
    return_stmt,
    break_stmt,
    continue_stmt,
    labeled_stmt,
    export_decl,

    // Destructuring Patterns
    ident_pat,
    array_pat,
    object_pat,
    prop_pat,
    assign_pat,
    rest_elem,

    // Expressions
    ident_expr,
    private_ident_expr,
    num_lit,
    str_lit,
    bool_lit,
    null_lit,
    this_expr,
    super_expr,
    array_lit,
    object_lit,
    object_prop,
    spread_elem,
    template_lit,
    unary_expr,
    update_expr,
    binary_expr,
    logical_expr,
    assign_expr,
    cond_expr,
    seq_expr,
    call_expr,
    new_expr,
    member_expr,
};

pub const AstNode = struct {
    kind: NodeKind = .empty,
    op: u8 = 0,
    flags: u8 = 0, // bit0=async/prefix/optional/static, bit1=computed/shorthand/private, bit2=expr_body
    extra: u8 = 0,
    tok_start: u32 = 0,
    tok_len: u16 = 0,
    child_len: u16 = 0,
    name_hash: u32 = 0,
    a: u32 = NONE,
    b: u32 = NONE,
    c: u32 = NONE,
    d: u32 = NONE,
    child_start: u32 = 0,
};

pub const NODE_CAP: usize = 6144;
pub const CHILD_CAP: usize = 12288;

pub const AstPool = struct {
    nodes: [NODE_CAP]AstNode = @splat(AstNode{}),
    node_len: usize = 1,
    children: [CHILD_CAP]u32 = @splat(NONE),
    child_len: usize = 0,

    pub fn reset(self: *AstPool) void {
        self.node_len = 1; // index 0 reserved for NONE
        self.nodes[0] = .{};
        self.child_len = 0;
    }

    pub fn push(self: *AstPool, node: AstNode) u32 {
        if (self.node_len >= NODE_CAP) return NONE;
        const id: u32 = @intCast(self.node_len);
        self.nodes[self.node_len] = node;
        self.node_len += 1;
        return id;
    }

    pub fn pushChildren(self: *AstPool, items: []const u32) struct { start: u32, len: u16 } {
        const start: u32 = @intCast(self.child_len);
        var cnt: u16 = 0;
        for (items) |it| {
            if (self.child_len >= CHILD_CAP) break;
            self.children[self.child_len] = it;
            self.child_len += 1;
            cnt += 1;
        }
        return .{ .start = start, .len = cnt };
    }

    pub fn childSlice(self: *const AstPool, node: AstNode) []const u32 {
        const s: usize = node.child_start;
        const e: usize = @min(s + node.child_len, self.child_len);
        return self.children[s..e];
    }

    pub fn hashTree(self: *const AstPool, root: u32, hasher: *std.hash.Fnv1a_64) void {
        if (root == NONE or root >= self.node_len) {
            hasher.update(&[_]u8{0xFF});
            return;
        }
        const n = self.nodes[root];
        var hdr: [12]u8 = undefined;
        hdr[0] = @intFromEnum(n.kind);
        hdr[1] = n.op;
        hdr[2] = n.flags;
        hdr[3] = n.extra;
        std.mem.writeInt(u32, hdr[4..8], n.name_hash, .little);
        std.mem.writeInt(u16, hdr[8..10], n.tok_len, .little);
        std.mem.writeInt(u16, hdr[10..12], n.child_len, .little);
        hasher.update(&hdr);

        if (n.a != NONE) self.hashTree(n.a, hasher);
        if (n.b != NONE) self.hashTree(n.b, hasher);
        if (n.c != NONE) self.hashTree(n.c, hasher);
        if (n.d != NONE) self.hashTree(n.d, hasher);

        for (self.childSlice(n)) |ch| {
            self.hashTree(ch, hasher);
        }
    }
};
