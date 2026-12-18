const lex = @import("lexer.zig");
const Token = lex.Token;
const TokenKind = lex.TokenKind;
const Lexer = lex.Lexer;

pub const MAX_NODES: usize = 2048;
pub const MAX_STMTS: usize = 64;
pub const MAX_LIST: usize = 512;
pub const NONE: u16 = 0xFFFF;

pub const ExprKind = enum(u8) {
    lit_int,
    lit_str,
    lit_bool,
    lit_null,
    star,
    ident,
    member,
    unary,
    binary,
    call,
    between,
    in_list,
    is_null,
    case_expr,
    cast_expr,
    exists_subquery,
    scalar_subquery,
};

pub const ExprNode = struct {
    kind: ExprKind,
    op: TokenKind,
    flags: u8, // e.g., negated / distinct
    a: u16,
    b: u16,
    c: u16,
    val: i64,
    hash: u64,
};

pub const JoinKind = enum(u8) {
    inner,
    left,
    right,
    full,
    cross,
};

pub const JoinClause = struct {
    kind: JoinKind,
    table_hash: u64,
    alias_hash: u64,
    subquery_stmt: u16,
    on_expr: u16,
};

pub const SelectItem = struct {
    expr: u16,
    alias_hash: u64,
};

pub const OrderItem = struct {
    expr: u16,
    descending: bool,
};

pub const CteDef = struct {
    name_hash: u64,
    recursive: bool,
    stmt: u16,
};

pub const SelectStmt = struct {
    distinct: bool,
    cte_start: u16,
    cte_count: u16,
    proj_start: u16,
    proj_count: u16,
    from_table_hash: u64,
    from_alias_hash: u64,
    from_subquery: u16,
    join_start: u16,
    join_count: u16,
    where_expr: u16,
    group_start: u16,
    group_count: u16,
    having_expr: u16,
    order_start: u16,
    order_count: u16,
    limit_expr: u16,
    offset_expr: u16,
    union_next: u16,
    union_all: bool,
};

pub const Parser = struct {
    lexer: Lexer,
    cur: Token,
    peek: Token,
    err_count: u32,

    nodes: [MAX_NODES]ExprNode,
    node_count: u16,

    stmts: [MAX_STMTS]SelectStmt,
    stmt_count: u16,

    ctes: [MAX_LIST]CteDef,
    cte_count: u16,

    projs: [MAX_LIST]SelectItem,
    proj_count: u16,

    joins: [MAX_LIST]JoinClause,
    join_count: u16,

    expr_lists: [MAX_LIST]u16,
    expr_list_count: u16,

    orders: [MAX_LIST]OrderItem,
    order_count: u16,

    pub fn reset(self: *Parser, src: []const u8) void {
        self.lexer = Lexer.init(src);
        self.cur = self.lexer.nextToken();
        self.peek = self.lexer.nextToken();
        self.err_count = 0;
        self.node_count = 0;
        self.stmt_count = 0;
        self.cte_count = 0;
        self.proj_count = 0;
        self.join_count = 0;
        self.expr_list_count = 0;
        self.order_count = 0;
    }

    pub fn advance(self: *Parser) Token {
        const prev = self.cur;
        self.cur = self.peek;
        self.peek = self.lexer.nextToken();
        return prev;
    }

    fn match(self: *Parser, kind: TokenKind) bool {
        if (self.cur.kind == kind) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn expect(self: *Parser, kind: TokenKind) void {
        if (self.cur.kind == kind) {
            _ = self.advance();
        } else {
            self.err_count += 1;
        }
    }

    fn allocNode(self: *Parser, node: ExprNode) u16 {
        if (self.node_count >= MAX_NODES) {
            self.err_count += 1;
            return NONE;
        }
        const id = self.node_count;
        self.nodes[id] = node;
        self.node_count += 1;
        return id;
    }

    fn bindingPower(kind: TokenKind) u8 {
        return switch (kind) {
            .kw_or => 10,
            .kw_and => 20,
            .eq, .neq, .lt, .lte, .gt, .gte, .kw_like, .kw_in, .kw_between, .kw_is => 40,
            .kw_not => 40, // for NOT IN / NOT LIKE / NOT BETWEEN
            .plus, .minus, .concat => 50,
            .star, .slash, .percent => 60,
            .dot => 80,
            else => 0,
        };
    }

    pub fn parseExpression(self: *Parser, min_bp: u8) u16 {
        var lhs = self.parsePrefix();
        if (lhs == NONE) return NONE;

        while (true) {
            const op = self.cur.kind;
            // Handle NOT IN / NOT LIKE / NOT BETWEEN
            if (op == .kw_not) {
                const next = self.peek.kind;
                if (next != .kw_in and next != .kw_like and next != .kw_between) break;
                const bp = bindingPower(next);
                if (bp < min_bp) break;
                _ = self.advance(); // consume NOT
                lhs = self.parseInfix(lhs, next, true, bp);
                continue;
            }

            const bp = bindingPower(op);
            if (bp == 0 or bp < min_bp) break;
            lhs = self.parseInfix(lhs, op, false, bp);
        }
        return lhs;
    }

    fn parsePrefix(self: *Parser) u16 {
        const tok = self.cur;
        switch (tok.kind) {
            .number => {
                _ = self.advance();
                return self.allocNode(.{
                    .kind = .lit_int,
                    .op = .number,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = tok.num_val,
                    .hash = tok.hash,
                });
            },
            .string => {
                _ = self.advance();
                return self.allocNode(.{
                    .kind = .lit_str,
                    .op = .string,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = tok.num_val,
                    .hash = tok.hash,
                });
            },
            .kw_true, .kw_false => {
                _ = self.advance();
                const bval: i64 = if (tok.kind == .kw_true) 1 else 0;
                return self.allocNode(.{
                    .kind = .lit_bool,
                    .op = tok.kind,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = bval,
                    .hash = @as(u64, @intCast(bval + 17)),
                });
            },
            .kw_null => {
                _ = self.advance();
                return self.allocNode(.{
                    .kind = .lit_null,
                    .op = .kw_null,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = 0x55aa_1122,
                });
            },
            .star => {
                _ = self.advance();
                return self.allocNode(.{
                    .kind = .star,
                    .op = .star,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = 0x2a2a,
                });
            },
            .minus, .plus, .kw_not => {
                _ = self.advance();
                const bp: u8 = if (tok.kind == .kw_not) 30 else 70;
                const operand = self.parseExpression(bp);
                return self.allocNode(.{
                    .kind = .unary,
                    .op = tok.kind,
                    .flags = 0,
                    .a = operand,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = @intFromEnum(tok.kind),
                });
            },
            .lparen => {
                _ = self.advance();
                if (self.cur.kind == .kw_select or self.cur.kind == .kw_with) {
                    const sub = self.parseSelectStatement();
                    self.expect(.rparen);
                    return self.allocNode(.{
                        .kind = .scalar_subquery,
                        .op = .kw_select,
                        .flags = 0,
                        .a = sub,
                        .b = NONE,
                        .c = NONE,
                        .val = 0,
                        .hash = 0x51b9_0001,
                    });
                }
                const inner = self.parseExpression(0);
                self.expect(.rparen);
                return inner;
            },
            .kw_exists => {
                _ = self.advance();
                self.expect(.lparen);
                const sub = self.parseSelectStatement();
                self.expect(.rparen);
                return self.allocNode(.{
                    .kind = .exists_subquery,
                    .op = .kw_exists,
                    .flags = 0,
                    .a = sub,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = 0xe715_7500,
                });
            },
            .kw_cast => {
                _ = self.advance();
                self.expect(.lparen);
                const inner = self.parseExpression(0);
                self.expect(.kw_as);
                const type_tok = self.advance();
                if (self.match(.lparen)) {
                    while (self.cur.kind != .rparen and self.cur.kind != .eof) {
                        _ = self.advance();
                    }
                    self.expect(.rparen);
                }
                self.expect(.rparen);
                return self.allocNode(.{
                    .kind = .cast_expr,
                    .op = .kw_cast,
                    .flags = 0,
                    .a = inner,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = type_tok.hash,
                });
            },
            .kw_case => {
                _ = self.advance();
                var base_expr: u16 = NONE;
                if (self.cur.kind != .kw_when) {
                    base_expr = self.parseExpression(0);
                }
                const list_start = self.expr_list_count;
                var pair_count: u16 = 0;
                while (self.match(.kw_when)) {
                    const cond = self.parseExpression(0);
                    self.expect(.kw_then);
                    const res = self.parseExpression(0);
                    if (self.expr_list_count + 2 <= MAX_LIST) {
                        self.expr_lists[self.expr_list_count] = cond;
                        self.expr_lists[self.expr_list_count + 1] = res;
                        self.expr_list_count += 2;
                        pair_count += 1;
                    }
                }
                var else_expr: u16 = NONE;
                if (self.match(.kw_else)) {
                    else_expr = self.parseExpression(0);
                }
                self.expect(.kw_end);
                return self.allocNode(.{
                    .kind = .case_expr,
                    .op = .kw_case,
                    .flags = @intCast(pair_count),
                    .a = base_expr,
                    .b = list_start,
                    .c = else_expr,
                    .val = 0,
                    .hash = 0xca5e_0000 ^ @as(u64, pair_count),
                });
            },
            .ident => {
                _ = self.advance();
                if (self.match(.lparen)) {
                    var distinct_flag: u8 = 0;
                    if (self.match(.kw_distinct)) distinct_flag = 1;
                    const arg_start = self.expr_list_count;
                    var arg_count: u16 = 0;
                    if (self.cur.kind != .rparen) {
                        while (true) {
                            const arg = self.parseExpression(0);
                            if (self.expr_list_count < MAX_LIST) {
                                self.expr_lists[self.expr_list_count] = arg;
                                self.expr_list_count += 1;
                                arg_count += 1;
                            }
                            if (!self.match(.comma)) break;
                        }
                    }
                    self.expect(.rparen);
                    return self.allocNode(.{
                        .kind = .call,
                        .op = .ident,
                        .flags = distinct_flag,
                        .a = arg_start,
                        .b = arg_count,
                        .c = NONE,
                        .val = 0,
                        .hash = tok.hash,
                    });
                }
                return self.allocNode(.{
                    .kind = .ident,
                    .op = .ident,
                    .flags = 0,
                    .a = NONE,
                    .b = NONE,
                    .c = NONE,
                    .val = 0,
                    .hash = tok.hash,
                });
            },
            else => {
                self.err_count += 1;
                _ = self.advance();
                return NONE;
            },
        }
    }

    fn parseInfix(self: *Parser, lhs: u16, op: TokenKind, negated: bool, bp: u8) u16 {
        _ = self.advance(); // consume op

        if (op == .dot) {
            const member_tok = self.advance();
            const is_star: u8 = if (member_tok.kind == .star) 1 else 0;
            return self.allocNode(.{
                .kind = .member,
                .op = .dot,
                .flags = is_star,
                .a = lhs,
                .b = NONE,
                .c = NONE,
                .val = 0,
                .hash = member_tok.hash,
            });
        }

        if (op == .kw_is) {
            const is_not: u8 = if (self.match(.kw_not)) 1 else 0;
            self.expect(.kw_null);
            return self.allocNode(.{
                .kind = .is_null,
                .op = .kw_is,
                .flags = is_not,
                .a = lhs,
                .b = NONE,
                .c = NONE,
                .val = 0,
                .hash = 0x1500_0000 ^ @as(u64, is_not),
            });
        }

        if (op == .kw_between) {
            const lo = self.parseExpression(bp + 1);
            self.expect(.kw_and);
            const hi = self.parseExpression(bp + 1);
            return self.allocNode(.{
                .kind = .between,
                .op = .kw_between,
                .flags = if (negated) 1 else 0,
                .a = lhs,
                .b = lo,
                .c = hi,
                .val = 0,
                .hash = 0xbe7e_0000,
            });
        }

        if (op == .kw_in) {
            self.expect(.lparen);
            if (self.cur.kind == .kw_select or self.cur.kind == .kw_with) {
                const sub = self.parseSelectStatement();
                self.expect(.rparen);
                return self.allocNode(.{
                    .kind = .in_list,
                    .op = .kw_in,
                    .flags = (if (negated) @as(u8, 1) else 0) | 2, // bit 1 => subquery
                    .a = lhs,
                    .b = sub,
                    .c = 1,
                    .val = 0,
                    .hash = 0x1a5b_0000,
                });
            }
            const list_start = self.expr_list_count;
            var count: u16 = 0;
            while (self.cur.kind != .rparen and self.cur.kind != .eof) {
                const item = self.parseExpression(0);
                if (self.expr_list_count < MAX_LIST) {
                    self.expr_lists[self.expr_list_count] = item;
                    self.expr_list_count += 1;
                    count += 1;
                }
                if (!self.match(.comma)) break;
            }
            self.expect(.rparen);
            return self.allocNode(.{
                .kind = .in_list,
                .op = .kw_in,
                .flags = if (negated) 1 else 0,
                .a = lhs,
                .b = list_start,
                .c = count,
                .val = 0,
                .hash = 0x1a11_0000 ^ @as(u64, count),
            });
        }

        const rhs = self.parseExpression(bp + 1);
        return self.allocNode(.{
            .kind = .binary,
            .op = op,
            .flags = if (negated) 1 else 0,
            .a = lhs,
            .b = rhs,
            .c = NONE,
            .val = 0,
            .hash = @intFromEnum(op),
        });
    }

    fn parseOptionalAlias(self: *Parser) u64 {
        if (self.match(.kw_as)) {
            if (self.cur.kind == .ident) {
                return self.advance().hash;
            }
            self.err_count += 1;
            return 0;
        }
        if (self.cur.kind == .ident) {
            return self.advance().hash;
        }
        return 0;
    }

    pub fn parseSelectStatement(self: *Parser) u16 {
        if (self.stmt_count >= MAX_STMTS) {
            self.err_count += 1;
            return NONE;
        }
        const stmt_id = self.stmt_count;
        self.stmt_count += 1;

        var stmt = SelectStmt{
            .distinct = false,
            .cte_start = self.cte_count,
            .cte_count = 0,
            .proj_start = 0,
            .proj_count = 0,
            .from_table_hash = 0,
            .from_alias_hash = 0,
            .from_subquery = NONE,
            .join_start = 0,
            .join_count = 0,
            .where_expr = NONE,
            .group_start = 0,
            .group_count = 0,
            .having_expr = NONE,
            .order_start = 0,
            .order_count = 0,
            .limit_expr = NONE,
            .offset_expr = NONE,
            .union_next = NONE,
            .union_all = false,
        };

        // Optional WITH [RECURSIVE] CTE list
        if (self.match(.kw_with)) {
            const is_rec = self.match(.kw_recursive);
            stmt.cte_start = self.cte_count;
            while (true) {
                const name_tok = self.advance();
                if (name_tok.kind != .ident) self.err_count += 1;
                // Optional column list (a, b, ...)
                if (self.match(.lparen)) {
                    while (self.cur.kind != .rparen and self.cur.kind != .eof) {
                        _ = self.advance();
                    }
                    self.expect(.rparen);
                }
                self.expect(.kw_as);
                self.expect(.lparen);
                const cte_body = self.parseSelectStatement();
                self.expect(.rparen);
                if (self.cte_count < MAX_LIST) {
                    self.ctes[self.cte_count] = .{
                        .name_hash = name_tok.hash,
                        .recursive = is_rec,
                        .stmt = cte_body,
                    };
                    self.cte_count += 1;
                    stmt.cte_count += 1;
                }
                if (!self.match(.comma)) break;
            }
        }

        self.expect(.kw_select);
        stmt.distinct = self.match(.kw_distinct);

        // Projection list
        stmt.proj_start = self.proj_count;
        while (true) {
            const expr = self.parseExpression(0);
            const alias = self.parseOptionalAlias();
            if (self.proj_count < MAX_LIST) {
                self.projs[self.proj_count] = .{ .expr = expr, .alias_hash = alias };
                self.proj_count += 1;
                stmt.proj_count += 1;
            }
            if (!self.match(.comma)) break;
        }

        // FROM clause
        if (self.match(.kw_from)) {
            if (self.match(.lparen)) {
                stmt.from_subquery = self.parseSelectStatement();
                self.expect(.rparen);
            } else {
                const tbl = self.advance();
                stmt.from_table_hash = tbl.hash;
                if (self.match(.dot)) {
                    const sub_tbl = self.advance();
                    stmt.from_table_hash ^= sub_tbl.hash *% 31;
                }
            }
            stmt.from_alias_hash = self.parseOptionalAlias();

            // JOIN clauses
            stmt.join_start = self.join_count;
            while (true) {
                var jkind: ?JoinKind = null;
                if (self.match(.kw_join)) {
                    jkind = .inner;
                } else if (self.match(.kw_inner)) {
                    self.expect(.kw_join);
                    jkind = .inner;
                } else if (self.match(.kw_left)) {
                    _ = self.match(.kw_outer);
                    self.expect(.kw_join);
                    jkind = .left;
                } else if (self.match(.kw_right)) {
                    _ = self.match(.kw_outer);
                    self.expect(.kw_join);
                    jkind = .right;
                } else if (self.match(.kw_full)) {
                    _ = self.match(.kw_outer);
                    self.expect(.kw_join);
                    jkind = .full;
                } else if (self.match(.kw_cross)) {
                    self.expect(.kw_join);
                    jkind = .cross;
                }
                if (jkind == null) break;

                var j_tbl: u64 = 0;
                var j_sub: u16 = NONE;
                if (self.match(.lparen)) {
                    j_sub = self.parseSelectStatement();
                    self.expect(.rparen);
                } else {
                    j_tbl = self.advance().hash;
                }
                const j_alias = self.parseOptionalAlias();
                var on_expr: u16 = NONE;
                if (self.match(.kw_on)) {
                    on_expr = self.parseExpression(0);
                }
                if (self.join_count < MAX_LIST) {
                    self.joins[self.join_count] = .{
                        .kind = jkind.?,
                        .table_hash = j_tbl,
                        .alias_hash = j_alias,
                        .subquery_stmt = j_sub,
                        .on_expr = on_expr,
                    };
                    self.join_count += 1;
                    stmt.join_count += 1;
                }
            }
        }

        // WHERE clause
        if (self.match(.kw_where)) {
            stmt.where_expr = self.parseExpression(0);
        }

        // GROUP BY clause
        if (self.match(.kw_group)) {
            self.expect(.kw_by);
            stmt.group_start = self.expr_list_count;
            while (true) {
                const g = self.parseExpression(0);
                if (self.expr_list_count < MAX_LIST) {
                    self.expr_lists[self.expr_list_count] = g;
                    self.expr_list_count += 1;
                    stmt.group_count += 1;
                }
                if (!self.match(.comma)) break;
            }
        }

        // HAVING clause
        if (self.match(.kw_having)) {
            stmt.having_expr = self.parseExpression(0);
        }

        // UNION [ALL]
        if (self.match(.kw_union)) {
            stmt.union_all = self.match(.kw_all);
            stmt.union_next = self.parseSelectStatement();
        }

        // ORDER BY clause
        if (self.match(.kw_order)) {
            self.expect(.kw_by);
            stmt.order_start = self.order_count;
            while (true) {
                const oe = self.parseExpression(0);
                var desc = false;
                if (self.match(.kw_desc)) {
                    desc = true;
                } else {
                    _ = self.match(.kw_asc);
                }
                if (self.order_count < MAX_LIST) {
                    self.orders[self.order_count] = .{ .expr = oe, .descending = desc };
                    self.order_count += 1;
                    stmt.order_count += 1;
                }
                if (!self.match(.comma)) break;
            }
        }

        // LIMIT / OFFSET
        if (self.match(.kw_limit)) {
            stmt.limit_expr = self.parseExpression(0);
        }
        if (self.match(.kw_offset)) {
            stmt.offset_expr = self.parseExpression(0);
        }

        self.stmts[stmt_id] = stmt;
        return stmt_id;
    }

    fn mix64(h: u64, x: u64) u64 {
        var z = h ^ x;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn evalExpr(self: *const Parser, id: u16, row_seed: u64, out_hash: *u64) i64 {
        if (id == NONE or id >= self.node_count) return 0;
        const n = self.nodes[id];
        out_hash.* = mix64(out_hash.*, (@as(u64, @intFromEnum(n.kind)) << 16) ^ (@as(u64, @intFromEnum(n.op)) << 8) ^ n.flags ^ n.hash);

        return switch (n.kind) {
            .lit_int, .lit_bool => n.val,
            .lit_str => n.val,
            .lit_null => 0,
            .star => 1,
            .ident => @as(i64, @intCast((n.hash ^ row_seed) & 0x3FF)) - 256,
            .member => blk: {
                const base = self.evalExpr(n.a, row_seed, out_hash);
                const field: i64 = @as(i64, @intCast((n.hash ^ row_seed) & 0x1FF));
                break :blk (base *% 3 +% field) & 0xFFFF;
            },
            .unary => blk: {
                const v = self.evalExpr(n.a, row_seed, out_hash);
                break :blk switch (n.op) {
                    .minus => -%v,
                    .plus => v,
                    .kw_not => if (v == 0) 1 else 0,
                    else => v,
                };
            },
            .binary => blk: {
                const lv = self.evalExpr(n.a, row_seed, out_hash);
                const rv = self.evalExpr(n.b, row_seed, out_hash);
                const res: i64 = switch (n.op) {
                    .plus => lv +% rv,
                    .minus => lv -% rv,
                    .star => lv *% rv,
                    .slash => if (rv != 0) @divTrunc(lv, rv) else lv,
                    .percent => if (rv != 0) @rem(lv, rv) else 0,
                    .concat => (lv << 5) ^ rv,
                    .eq => if (lv == rv) 1 else 0,
                    .neq => if (lv != rv) 1 else 0,
                    .lt => if (lv < rv) 1 else 0,
                    .lte => if (lv <= rv) 1 else 0,
                    .gt => if (lv > rv) 1 else 0,
                    .gte => if (lv >= rv) 1 else 0,
                    .kw_and => if (lv != 0 and rv != 0) 1 else 0,
                    .kw_or => if (lv != 0 or rv != 0) 1 else 0,
                    .kw_like => if (((lv ^ rv) & 7) == 0) 1 else 0,
                    else => lv ^ rv,
                };
                break :blk if (n.flags != 0) (if (res == 0) 1 else 0) else res;
            },
            .call => blk: {
                var acc: i64 = @as(i64, @intCast(n.hash & 0xFF));
                var i: u16 = 0;
                while (i < n.b) : (i += 1) {
                    const av = self.evalExpr(self.expr_lists[n.a + i], row_seed, out_hash);
                    acc = acc *% 31 +% av;
                }
                break :blk acc;
            },
            .between => blk: {
                const v = self.evalExpr(n.a, row_seed, out_hash);
                const lo = self.evalExpr(n.b, row_seed, out_hash);
                const hi = self.evalExpr(n.c, row_seed, out_hash);
                const inside = (v >= lo and v <= hi);
                const hit = if (n.flags != 0) !inside else inside;
                break :blk if (hit) 1 else 0;
            },
            .in_list => blk: {
                const v = self.evalExpr(n.a, row_seed, out_hash);
                if ((n.flags & 2) != 0) {
                    const sub_h = self.evalStmt(n.b, row_seed, out_hash);
                    break :blk @as(i64, @intCast((sub_h ^ @as(u64, @bitCast(v))) & 1));
                }
                var found = false;
                var i: u16 = 0;
                while (i < n.c) : (i += 1) {
                    const iv = self.evalExpr(self.expr_lists[n.b + i], row_seed, out_hash);
                    if (iv == v) found = true;
                }
                const hit = if ((n.flags & 1) != 0) !found else found;
                break :blk if (hit) 1 else 0;
            },
            .is_null => blk: {
                const v = self.evalExpr(n.a, row_seed, out_hash);
                const is_n = (v == 0);
                break :blk if ((n.flags != 0) != is_n) 1 else 0;
            },
            .case_expr => blk: {
                const has_base = (n.a != NONE);
                const base_val = if (has_base) self.evalExpr(n.a, row_seed, out_hash) else 0;
                var result: i64 = 0;
                var matched = false;
                var i: u16 = 0;
                while (i < n.flags) : (i += 1) {
                    const cond = self.evalExpr(self.expr_lists[n.b + i * 2], row_seed, out_hash);
                    const then_v = self.evalExpr(self.expr_lists[n.b + i * 2 + 1], row_seed, out_hash);
                    if (!matched) {
                        const ok = if (has_base) (base_val == cond) else (cond != 0);
                        if (ok) {
                            result = then_v;
                            matched = true;
                        }
                    }
                }
                const else_v = if (n.c != NONE) self.evalExpr(n.c, row_seed, out_hash) else 0;
                break :blk if (matched) result else else_v;
            },
            .cast_expr => self.evalExpr(n.a, row_seed, out_hash),
            .exists_subquery, .scalar_subquery => blk: {
                const sh = self.evalStmt(n.a, row_seed, out_hash);
                break :blk @as(i64, @intCast(sh & 0x7FFF));
            },
        };
    }

    pub fn evalStmt(self: *const Parser, stmt_id: u16, row_seed: u64, out_hash: *u64) u64 {
        if (stmt_id == NONE or stmt_id >= self.stmt_count) return 0;
        const s = self.stmts[stmt_id];

        var acc: u64 = 0x9e3779b97f4a7c15;
        acc = mix64(acc, s.from_table_hash ^ s.from_alias_hash ^ (@as(u64, @intFromBool(s.distinct)) << 7));

        var i: u16 = 0;
        while (i < s.cte_count) : (i += 1) {
            const cte = self.ctes[s.cte_start + i];
            acc = mix64(acc, cte.name_hash ^ @intFromBool(cte.recursive));
            acc = mix64(acc, self.evalStmt(cte.stmt, row_seed +% i, out_hash));
        }

        if (s.from_subquery != NONE) {
            acc = mix64(acc, self.evalStmt(s.from_subquery, row_seed +% 17, out_hash));
        }

        i = 0;
        while (i < s.proj_count) : (i += 1) {
            const p = self.projs[s.proj_start + i];
            const pv = self.evalExpr(p.expr, row_seed +% i, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(pv)) ^ p.alias_hash);
        }

        i = 0;
        while (i < s.join_count) : (i += 1) {
            const j = self.joins[s.join_start + i];
            acc = mix64(acc, j.table_hash ^ j.alias_hash ^ @intFromEnum(j.kind));
            if (j.subquery_stmt != NONE) {
                acc = mix64(acc, self.evalStmt(j.subquery_stmt, row_seed +% 31 +% i, out_hash));
            }
            if (j.on_expr != NONE) {
                const ov = self.evalExpr(j.on_expr, row_seed +% i, out_hash);
                acc = mix64(acc, @as(u64, @bitCast(ov)));
            }
        }

        if (s.where_expr != NONE) {
            const wv = self.evalExpr(s.where_expr, row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(wv)));
        }

        i = 0;
        while (i < s.group_count) : (i += 1) {
            const gv = self.evalExpr(self.expr_lists[s.group_start + i], row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(gv)));
        }

        if (s.having_expr != NONE) {
            const hv = self.evalExpr(s.having_expr, row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(hv)));
        }

        i = 0;
        while (i < s.order_count) : (i += 1) {
            const o = self.orders[s.order_start + i];
            const ov = self.evalExpr(o.expr, row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(ov)) ^ @intFromBool(o.descending));
        }

        if (s.limit_expr != NONE) {
            const lv = self.evalExpr(s.limit_expr, row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(lv)));
        }
        if (s.offset_expr != NONE) {
            const fv = self.evalExpr(s.offset_expr, row_seed, out_hash);
            acc = mix64(acc, @as(u64, @bitCast(fv)));
        }
        if (s.union_next != NONE) {
            acc = mix64(acc, self.evalStmt(s.union_next, row_seed +% 97, out_hash) ^ @intFromBool(s.union_all));
        }

        out_hash.* = mix64(out_hash.*, acc);
        return acc;
    }
};
