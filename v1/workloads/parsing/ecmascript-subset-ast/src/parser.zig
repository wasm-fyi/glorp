const std = @import("std");
const lex = @import("lexer.zig");
const ast_mod = @import("ast.zig");
const TokKind = lex.TokKind;
const Token = lex.Token;
const AstNode = ast_mod.AstNode;
const AstPool = ast_mod.AstPool;
const NodeKind = ast_mod.NodeKind;
const VarKind = ast_mod.VarKind;
const MethodKind = ast_mod.MethodKind;
const NONE = ast_mod.NONE;

/// Explicit Pratt Binding-Power Table entry: (left_bp, right_bp)
/// Left-associative: right_bp = left_bp + 1
/// Right-associative (`**`, assignments, `?:`): right_bp = left_bp
pub const BindingPower = struct {
    left: u8,
    right: u8,
};

pub fn infixBP(kind: TokKind, allow_in: bool) ?BindingPower {
    return switch (kind) {
        // Assignment operators (right-associative, BP = 4)
        .eq,
        .plus_eq,
        .minus_eq,
        .star_eq,
        .star_star_eq,
        .slash_eq,
        .percent_eq,
        .shl_eq,
        .shr_eq,
        .ushr_eq,
        .amp_eq,
        .pipe_eq,
        .caret_eq,
        .and_and_eq,
        .or_or_eq,
        .nullish_eq,
        => .{ .left = 4, .right = 4 },

        // Ternary conditional (right-associative, BP = 6)
        .question => .{ .left = 6, .right = 6 },

        // Nullish coalescing & logical OR/AND
        .nullish => .{ .left = 8, .right = 9 },
        .or_or => .{ .left = 10, .right = 11 },
        .and_and => .{ .left = 12, .right = 13 },

        // Bitwise OR, XOR, AND
        .pipe => .{ .left = 14, .right = 15 },
        .caret => .{ .left = 16, .right = 17 },
        .amp => .{ .left = 18, .right = 19 },

        // Equality
        .eq_eq, .not_eq, .eq_eq_eq, .not_eq_eq => .{ .left = 20, .right = 21 },

        // Relational (`in` is suppressed inside `for (init in/of ...)` headers!)
        .lt, .le, .gt, .ge, .kw_instanceof => .{ .left = 22, .right = 23 },
        .kw_in => if (allow_in) .{ .left = 22, .right = 23 } else null,

        // Bitwise shifts
        .shl, .shr, .ushr => .{ .left = 24, .right = 25 },

        // Additive
        .plus, .minus => .{ .left = 26, .right = 27 },

        // Multiplicative
        .star, .slash, .percent => .{ .left = 28, .right = 29 },

        // Exponentiation (right-associative!)
        .star_star => .{ .left = 30, .right = 30 },

        else => null,
    };
}

pub const ParseStats = struct {
    asi_inserted: u32 = 0,
    asi_restricted_breaks: u32 = 0,
    arrows_parsed: u32 = 0,
    classes_parsed: u32 = 0,
    destructurings: u32 = 0,
    templates_parsed: u32 = 0,
    errors: u32 = 0,
};

pub const Parser = struct {
    src: []const u8,
    toks: []const Token,
    pos: usize = 0,
    ast: *AstPool,
    stats: ParseStats = .{},

    pub fn init(src: []const u8, toks: []const Token, ast: *AstPool) Parser {
        return .{ .src = src, .toks = toks, .ast = ast };
    }

    inline fn cur(self: *const Parser) Token {
        return if (self.pos < self.toks.len) self.toks[self.pos] else Token{};
    }

    inline fn peekAt(self: *const Parser, delta: usize) Token {
        const idx = self.pos + delta;
        return if (idx < self.toks.len) self.toks[idx] else Token{};
    }

    inline fn bump(self: *Parser) Token {
        const t = self.cur();
        if (self.pos < self.toks.len and t.kind != .eof) self.pos += 1;
        return t;
    }

    inline fn eat(self: *Parser, kind: TokKind) bool {
        if (self.cur().kind == kind) {
            _ = self.bump();
            return true;
        }
        return false;
    }

    fn expect(self: *Parser, kind: TokKind) void {
        if (!self.eat(kind)) {
            self.stats.errors += 1;
        }
    }

    inline fn tokSlice(self: *const Parser, t: Token) []const u8 {
        const s: usize = t.start;
        const e: usize = @min(s + t.len, self.src.len);
        return self.src[s..e];
    }

    /// Automatic Semicolon Insertion (ECMA-262 §12.9.1):
    /// Consumes explicit `;` if present; otherwise inserts virtual `;` iff
    /// the current token is preceded by a LineTerminator, is `}`, or is EOF.
    fn expectSemicolon(self: *Parser) void {
        if (self.eat(.semi)) return;
        const t = self.cur();
        if (t.had_newline_before or t.kind == .rbrace or t.kind == .eof) {
            self.stats.asi_inserted += 1;
            return;
        }
        self.stats.errors += 1;
    }

    inline fn isIdentOrContextual(kind: TokKind) bool {
        return switch (kind) {
            .ident, .kw_async, .kw_of, .kw_get, .kw_set, .kw_static => true,
            else => false,
        };
    }

    inline fn isPropertyName(kind: TokKind) bool {
        return switch (kind) {
            .ident, .private_ident, .string, .number, .lbracket => true,
            // Keywords are valid property/method names in ECMAScript!
            .kw_var,
            .kw_let,
            .kw_const,
            .kw_function,
            .kw_return,
            .kw_if,
            .kw_else,
            .kw_for,
            .kw_while,
            .kw_do,
            .kw_switch,
            .kw_case,
            .kw_default,
            .kw_break,
            .kw_continue,
            .kw_try,
            .kw_catch,
            .kw_finally,
            .kw_throw,
            .kw_new,
            .kw_delete,
            .kw_typeof,
            .kw_void,
            .kw_in,
            .kw_instanceof,
            .kw_this,
            .kw_super,
            .kw_class,
            .kw_extends,
            .kw_static,
            .kw_async,
            .kw_await,
            .kw_true,
            .kw_false,
            .kw_null,
            .kw_of,
            .kw_get,
            .kw_set,
            .kw_export,
            .kw_import,
            => true,
            else => false,
        };
    }

    pub fn parseProgram(self: *Parser) u32 {
        var stmts: [256]u32 = undefined;
        var cnt: usize = 0;
        var guard: usize = 0;
        while (self.cur().kind != .eof and guard < 2048) : (guard += 1) {
            const before = self.pos;
            const s = self.parseStmt();
            if (s != NONE and cnt < stmts.len) {
                stmts[cnt] = s;
                cnt += 1;
            }
            if (self.pos == before) {
                self.stats.errors += 1;
                _ = self.bump();
            }
        }
        const ch = self.ast.pushChildren(stmts[0..cnt]);
        return self.ast.push(.{
            .kind = .program,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    // -------------------------------------------------------------------------
    // Statements & Declarations
    // -------------------------------------------------------------------------

    fn parseStmt(self: *Parser) u32 {
        return switch (self.cur().kind) {
            .semi => blk: {
                _ = self.bump();
                break :blk self.ast.push(.{ .kind = .empty_stmt });
            },
            .lbrace => self.parseBlockStmt(),
            .kw_var => self.parseVarDecl(.v_var, true),
            .kw_let => self.parseVarDecl(.v_let, true),
            .kw_const => self.parseVarDecl(.v_const, true),
            .kw_function => self.parseFuncDecl(false),
            .kw_async => blk: {
                if (self.peekAt(1).kind == .kw_function and !self.peekAt(1).had_newline_before) {
                    _ = self.bump();
                    break :blk self.parseFuncDecl(true);
                }
                break :blk self.parseExprStmt();
            },
            .kw_class => self.parseClass(true),
            .kw_if => self.parseIfStmt(),
            .kw_for => self.parseForStmt(),
            .kw_while => self.parseWhileStmt(),
            .kw_do => self.parseDoWhileStmt(),
            .kw_switch => self.parseSwitchStmt(),
            .kw_try => self.parseTryStmt(),
            .kw_throw => self.parseThrowStmt(),
            .kw_return => self.parseReturnStmt(),
            .kw_break => self.parseBreakOrContinue(true),
            .kw_continue => self.parseBreakOrContinue(false),
            .kw_export => self.parseExportDecl(),
            else => blk: {
                // Check for labeled statement: `ident : stmt`
                if (isIdentOrContextual(self.cur().kind) and self.peekAt(1).kind == .colon) {
                    const lbl = self.bump();
                    _ = self.bump(); // ':'
                    const body = self.parseStmt();
                    break :blk self.ast.push(.{
                        .kind = .labeled_stmt,
                        .tok_start = lbl.start,
                        .tok_len = lbl.len,
                        .name_hash = lbl.hash,
                        .a = body,
                    });
                }
                break :blk self.parseExprStmt();
            },
        };
    }

    fn parseExportDecl(self: *Parser) u32 {
        _ = self.bump(); // 'export'
        const is_default = self.eat(.kw_default);
        const inner = if (is_default) blk: {
            if (self.cur().kind == .kw_class) break :blk self.parseClass(false);
            if (self.cur().kind == .kw_function) break :blk self.parseFuncDecl(false);
            const e = self.parseAssignExpr(true);
            self.expectSemicolon();
            break :blk e;
        } else self.parseStmt();
        return self.ast.push(.{
            .kind = .export_decl,
            .flags = @intFromBool(is_default),
            .a = inner,
        });
    }

    fn parseBlockStmt(self: *Parser) u32 {
        self.expect(.lbrace);
        var stmts: [128]u32 = undefined;
        var cnt: usize = 0;
        while (self.cur().kind != .rbrace and self.cur().kind != .eof) {
            const before = self.pos;
            const s = self.parseStmt();
            if (s != NONE and cnt < stmts.len) {
                stmts[cnt] = s;
                cnt += 1;
            }
            if (self.pos == before) {
                self.stats.errors += 1;
                _ = self.bump();
            }
        }
        self.expect(.rbrace);
        const ch = self.ast.pushChildren(stmts[0..cnt]);
        return self.ast.push(.{
            .kind = .block_stmt,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseVarDecl(self: *Parser, vkind: VarKind, eat_semi: bool) u32 {
        _ = self.bump(); // var / let / const
        var decls: [32]u32 = undefined;
        var cnt: usize = 0;
        const allow_in = eat_semi;
        while (true) {
            const pat = self.parseBindingPattern();
            var init_expr: u32 = NONE;
            if (self.eat(.eq)) {
                init_expr = self.parseAssignExpr(allow_in);
            }
            const d = self.ast.push(.{
                .kind = .var_declarator,
                .op = @intFromEnum(vkind),
                .a = pat,
                .b = init_expr,
            });
            if (cnt < decls.len) {
                decls[cnt] = d;
                cnt += 1;
            }
            if (!self.eat(.comma)) break;
        }
        if (eat_semi) self.expectSemicolon();
        const ch = self.ast.pushChildren(decls[0..cnt]);
        return self.ast.push(.{
            .kind = .var_decl,
            .op = @intFromEnum(vkind),
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseFuncDecl(self: *Parser, is_async: bool) u32 {
        _ = self.bump(); // 'function'
        var name_tok = Token{};
        if (isIdentOrContextual(self.cur().kind)) {
            name_tok = self.bump();
        }
        const params = self.parseParamList();
        const body = self.parseBlockStmt();
        return self.ast.push(.{
            .kind = .func_decl,
            .flags = @intFromBool(is_async),
            .tok_start = name_tok.start,
            .tok_len = name_tok.len,
            .name_hash = name_tok.hash,
            .a = body,
            .child_start = params.start,
            .child_len = params.len,
        });
    }

    fn parseParamList(self: *Parser) struct { start: u32, len: u16 } {
        self.expect(.lparen);
        var params: [24]u32 = undefined;
        var cnt: usize = 0;
        while (self.cur().kind != .rparen and self.cur().kind != .eof) {
            const before = self.pos;
            const p = if (self.eat(.ellipsis)) blk: {
                const inner = self.parseBindingPattern();
                self.stats.destructurings += 1;
                break :blk self.ast.push(.{ .kind = .rest_elem, .a = inner });
            } else blk: {
                var pat = self.parseBindingPattern();
                if (self.eat(.eq)) {
                    const def = self.parseAssignExpr(true);
                    pat = self.ast.push(.{ .kind = .assign_pat, .a = pat, .b = def });
                }
                break :blk pat;
            };
            if (cnt < params.len) {
                params[cnt] = p;
                cnt += 1;
            }
            if (!self.eat(.comma)) break;
            if (self.pos == before) break;
        }
        self.expect(.rparen);
        const ch = self.ast.pushChildren(params[0..cnt]);
        return .{ .start = ch.start, .len = ch.len };
    }

    fn parseClass(self: *Parser, is_decl: bool) u32 {
        _ = self.bump(); // 'class'
        self.stats.classes_parsed += 1;
        var name_tok = Token{};
        if (isIdentOrContextual(self.cur().kind) and self.cur().kind != .kw_extends) {
            name_tok = self.bump();
        }
        var super_expr: u32 = NONE;
        if (self.eat(.kw_extends)) {
            super_expr = self.parseLeftHandSideExpr();
        }
        self.expect(.lbrace);
        var members: [64]u32 = undefined;
        var cnt: usize = 0;
        while (self.cur().kind != .rbrace and self.cur().kind != .eof) {
            const before = self.pos;
            if (self.eat(.semi)) continue;
            const m = self.parseClassMember();
            if (m != NONE and cnt < members.len) {
                members[cnt] = m;
                cnt += 1;
            }
            if (self.pos == before) {
                self.stats.errors += 1;
                _ = self.bump();
            }
        }
        self.expect(.rbrace);
        const ch = self.ast.pushChildren(members[0..cnt]);
        return self.ast.push(.{
            .kind = if (is_decl) .class_decl else .class_expr,
            .tok_start = name_tok.start,
            .tok_len = name_tok.len,
            .name_hash = name_tok.hash,
            .a = super_expr,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseClassMember(self: *Parser) u32 {
        var is_static = false;
        var is_async = false;
        var mkind: MethodKind = .method;

        if (self.cur().kind == .kw_static and self.peekAt(1).kind != .lparen and self.peekAt(1).kind != .eq and self.peekAt(1).kind != .semi) {
            _ = self.bump();
            is_static = true;
        }
        if (self.cur().kind == .kw_async and !self.peekAt(1).had_newline_before and self.peekAt(1).kind != .lparen and self.peekAt(1).kind != .eq) {
            _ = self.bump();
            is_async = true;
        } else if (self.cur().kind == .kw_get and self.peekAt(1).kind != .lparen and self.peekAt(1).kind != .eq) {
            _ = self.bump();
            mkind = .getter;
        } else if (self.cur().kind == .kw_set and self.peekAt(1).kind != .lparen and self.peekAt(1).kind != .eq) {
            _ = self.bump();
            mkind = .setter;
        }

        // Parse property/method key (identifier, #private, string, number, or [computed])
        var computed = false;
        var is_private = false;
        var key_tok = Token{};
        var key_expr: u32 = NONE;
        if (self.eat(.lbracket)) {
            computed = true;
            key_expr = self.parseAssignExpr(true);
            self.expect(.rbracket);
        } else if (isPropertyName(self.cur().kind)) {
            key_tok = self.bump();
            is_private = (key_tok.kind == .private_ident);
            if (!is_static and mkind == .method and std.mem.eql(u8, self.tokSlice(key_tok), "constructor")) {
                mkind = .ctor;
            }
        } else {
            self.stats.errors += 1;
            _ = self.bump();
            return NONE;
        }

        // Method iff followed by '('
        if (self.cur().kind == .lparen) {
            const params = self.parseParamList();
            const body = self.parseBlockStmt();
            var flags: u8 = 0;
            if (is_static) flags |= 1;
            if (computed) flags |= 2;
            if (is_async) flags |= 4;
            if (is_private) flags |= 8;
            return self.ast.push(.{
                .kind = .class_method,
                .op = @intFromEnum(mkind),
                .flags = flags,
                .tok_start = key_tok.start,
                .tok_len = key_tok.len,
                .name_hash = key_tok.hash,
                .a = key_expr,
                .b = body,
                .child_start = params.start,
                .child_len = params.len,
            });
        }

        // Class field: `name = expr;` or `name` (with ASI!)
        var init_expr: u32 = NONE;
        if (self.eat(.eq)) {
            init_expr = self.parseAssignExpr(true);
        }
        self.expectSemicolon();
        var flags: u8 = 0;
        if (is_static) flags |= 1;
        if (computed) flags |= 2;
        if (is_private) flags |= 8;
        return self.ast.push(.{
            .kind = .class_field,
            .flags = flags,
            .tok_start = key_tok.start,
            .tok_len = key_tok.len,
            .name_hash = key_tok.hash,
            .a = key_expr,
            .b = init_expr,
        });
    }

    fn parseIfStmt(self: *Parser) u32 {
        _ = self.bump();
        self.expect(.lparen);
        const cond = self.parseExpr(true);
        self.expect(.rparen);
        const then_s = self.parseStmt();
        const else_s = if (self.eat(.kw_else)) self.parseStmt() else NONE;
        return self.ast.push(.{ .kind = .if_stmt, .a = cond, .b = then_s, .c = else_s });
    }

    fn parseForStmt(self: *Parser) u32 {
        _ = self.bump();
        self.expect(.lparen);
        var init_node: u32 = NONE;
        if (!self.eat(.semi)) {
            if (self.cur().kind == .kw_var or self.cur().kind == .kw_let or self.cur().kind == .kw_const) {
                const vk: VarKind = switch (self.cur().kind) {
                    .kw_var => .v_var,
                    .kw_let => .v_let,
                    else => .v_const,
                };
                init_node = self.parseVarDecl(vk, false);
                if (self.eat(.kw_in)) {
                    const rhs = self.parseExpr(true);
                    self.expect(.rparen);
                    const body = self.parseStmt();
                    return self.ast.push(.{ .kind = .for_in_stmt, .a = init_node, .b = rhs, .c = body });
                }
                if (self.eat(.kw_of)) {
                    const rhs = self.parseAssignExpr(true);
                    self.expect(.rparen);
                    const body = self.parseStmt();
                    return self.ast.push(.{ .kind = .for_of_stmt, .a = init_node, .b = rhs, .c = body });
                }
                self.expect(.semi);
            } else {
                init_node = self.parseExpr(false); // disallow `in` operator here!
                if (self.eat(.kw_in)) {
                    const rhs = self.parseExpr(true);
                    self.expect(.rparen);
                    const body = self.parseStmt();
                    return self.ast.push(.{ .kind = .for_in_stmt, .a = init_node, .b = rhs, .c = body });
                }
                if (self.eat(.kw_of)) {
                    const rhs = self.parseAssignExpr(true);
                    self.expect(.rparen);
                    const body = self.parseStmt();
                    return self.ast.push(.{ .kind = .for_of_stmt, .a = init_node, .b = rhs, .c = body });
                }
                self.expect(.semi);
            }
        }
        const cond = if (self.cur().kind != .semi) self.parseExpr(true) else NONE;
        self.expect(.semi);
        const step = if (self.cur().kind != .rparen) self.parseExpr(true) else NONE;
        self.expect(.rparen);
        const body = self.parseStmt();
        return self.ast.push(.{ .kind = .for_stmt, .a = init_node, .b = cond, .c = step, .d = body });
    }

    fn parseWhileStmt(self: *Parser) u32 {
        _ = self.bump();
        self.expect(.lparen);
        const cond = self.parseExpr(true);
        self.expect(.rparen);
        const body = self.parseStmt();
        return self.ast.push(.{ .kind = .while_stmt, .a = cond, .b = body });
    }

    fn parseDoWhileStmt(self: *Parser) u32 {
        _ = self.bump();
        const body = self.parseStmt();
        self.expect(.kw_while);
        self.expect(.lparen);
        const cond = self.parseExpr(true);
        self.expect(.rparen);
        // ES6+: `do { ... } while (cond)` automatically gets ASI even on same line!
        if (!self.eat(.semi)) {
            self.stats.asi_inserted += 1;
        }
        return self.ast.push(.{ .kind = .do_while_stmt, .a = body, .b = cond });
    }

    fn parseSwitchStmt(self: *Parser) u32 {
        _ = self.bump();
        self.expect(.lparen);
        const disc = self.parseExpr(true);
        self.expect(.rparen);
        self.expect(.lbrace);
        var cases: [64]u32 = undefined;
        var ccnt: usize = 0;
        while (self.cur().kind != .rbrace and self.cur().kind != .eof) {
            var test_expr: u32 = NONE;
            if (self.eat(.kw_case)) {
                test_expr = self.parseExpr(true);
                self.expect(.colon);
            } else if (self.eat(.kw_default)) {
                self.expect(.colon);
            } else {
                self.stats.errors += 1;
                _ = self.bump();
                continue;
            }
            var cstmts: [32]u32 = undefined;
            var scnt: usize = 0;
            while (self.cur().kind != .kw_case and self.cur().kind != .kw_default and self.cur().kind != .rbrace and self.cur().kind != .eof) {
                const before = self.pos;
                const s = self.parseStmt();
                if (s != NONE and scnt < cstmts.len) {
                    cstmts[scnt] = s;
                    scnt += 1;
                }
                if (self.pos == before) _ = self.bump();
            }
            const ch = self.ast.pushChildren(cstmts[0..scnt]);
            const cnode = self.ast.push(.{
                .kind = .switch_case,
                .a = test_expr,
                .child_start = ch.start,
                .child_len = ch.len,
            });
            if (ccnt < cases.len) {
                cases[ccnt] = cnode;
                ccnt += 1;
            }
        }
        self.expect(.rbrace);
        const ch = self.ast.pushChildren(cases[0..ccnt]);
        return self.ast.push(.{
            .kind = .switch_stmt,
            .a = disc,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseTryStmt(self: *Parser) u32 {
        _ = self.bump();
        const block = self.parseBlockStmt();
        var catch_node: u32 = NONE;
        if (self.eat(.kw_catch)) {
            var param: u32 = NONE;
            if (self.eat(.lparen)) {
                param = self.parseBindingPattern();
                self.expect(.rparen);
            }
            const cbody = self.parseBlockStmt();
            catch_node = self.ast.push(.{ .kind = .catch_clause, .a = param, .b = cbody });
        }
        const fin_block = if (self.eat(.kw_finally)) self.parseBlockStmt() else NONE;
        return self.ast.push(.{ .kind = .try_stmt, .a = block, .b = catch_node, .c = fin_block });
    }

    /// Restricted production: `throw [no LineTerminator here] Expression`
    fn parseThrowStmt(self: *Parser) u32 {
        _ = self.bump();
        if (self.cur().had_newline_before) {
            self.stats.errors += 1; // Illegal newline after throw
            return self.ast.push(.{ .kind = .throw_stmt });
        }
        const arg = self.parseExpr(true);
        self.expectSemicolon();
        return self.ast.push(.{ .kind = .throw_stmt, .a = arg });
    }

    /// Restricted production: `return [no LineTerminator here] Expression?`
    fn parseReturnStmt(self: *Parser) u32 {
        _ = self.bump();
        const t = self.cur();
        if (t.kind == .semi) {
            _ = self.bump();
            return self.ast.push(.{ .kind = .return_stmt });
        }
        if (t.had_newline_before or t.kind == .rbrace or t.kind == .eof) {
            self.stats.asi_inserted += 1;
            if (t.had_newline_before and t.kind != .rbrace and t.kind != .eof) {
                self.stats.asi_restricted_breaks += 1;
            }
            return self.ast.push(.{ .kind = .return_stmt });
        }
        const arg = self.parseExpr(true);
        self.expectSemicolon();
        return self.ast.push(.{ .kind = .return_stmt, .a = arg });
    }

    /// Restricted production: `break/continue [no LineTerminator here] Label?`
    fn parseBreakOrContinue(self: *Parser, is_break: bool) u32 {
        _ = self.bump();
        const kind: NodeKind = if (is_break) .break_stmt else .continue_stmt;
        const t = self.cur();
        if (t.kind == .semi) {
            _ = self.bump();
            return self.ast.push(.{ .kind = kind });
        }
        if (t.had_newline_before or t.kind == .rbrace or t.kind == .eof) {
            self.stats.asi_inserted += 1;
            if (t.had_newline_before and isIdentOrContextual(t.kind)) {
                self.stats.asi_restricted_breaks += 1;
            }
            return self.ast.push(.{ .kind = kind });
        }
        var lbl = Token{};
        if (isIdentOrContextual(t.kind)) {
            lbl = self.bump();
        }
        self.expectSemicolon();
        return self.ast.push(.{
            .kind = kind,
            .tok_start = lbl.start,
            .tok_len = lbl.len,
            .name_hash = lbl.hash,
        });
    }

    fn parseExprStmt(self: *Parser) u32 {
        const e = self.parseExpr(true);
        self.expectSemicolon();
        return self.ast.push(.{ .kind = .expr_stmt, .a = e });
    }

    // -------------------------------------------------------------------------
    // Destructuring Binding Patterns: Ident, [a, , b = 1, ...r], {x, y: z = 2, [k]: v, ...r}
    // -------------------------------------------------------------------------

    fn parseBindingPattern(self: *Parser) u32 {
        switch (self.cur().kind) {
            .lbracket => {
                _ = self.bump();
                self.stats.destructurings += 1;
                var elems: [32]u32 = undefined;
                var cnt: usize = 0;
                while (self.cur().kind != .rbracket and self.cur().kind != .eof) {
                    if (self.eat(.comma)) {
                        // Elision (hole)
                        if (cnt < elems.len) {
                            elems[cnt] = NONE;
                            cnt += 1;
                        }
                        continue;
                    }
                    const item = if (self.eat(.ellipsis)) blk: {
                        const inner = self.parseBindingPattern();
                        break :blk self.ast.push(.{ .kind = .rest_elem, .a = inner });
                    } else blk: {
                        var pat = self.parseBindingPattern();
                        if (self.eat(.eq)) {
                            const def = self.parseAssignExpr(true);
                            pat = self.ast.push(.{ .kind = .assign_pat, .a = pat, .b = def });
                        }
                        break :blk pat;
                    };
                    if (cnt < elems.len) {
                        elems[cnt] = item;
                        cnt += 1;
                    }
                    if (!self.eat(.comma)) break;
                }
                self.expect(.rbracket);
                const ch = self.ast.pushChildren(elems[0..cnt]);
                return self.ast.push(.{
                    .kind = .array_pat,
                    .child_start = ch.start,
                    .child_len = ch.len,
                });
            },
            .lbrace => {
                _ = self.bump();
                self.stats.destructurings += 1;
                var props: [32]u32 = undefined;
                var cnt: usize = 0;
                while (self.cur().kind != .rbrace and self.cur().kind != .eof) {
                    if (self.eat(.ellipsis)) {
                        const inner = self.parseBindingPattern();
                        const rn = self.ast.push(.{ .kind = .rest_elem, .a = inner });
                        if (cnt < props.len) {
                            props[cnt] = rn;
                            cnt += 1;
                        }
                        _ = self.eat(.comma);
                        break;
                    }
                    var computed = false;
                    var key_tok = Token{};
                    var key_expr: u32 = NONE;
                    if (self.eat(.lbracket)) {
                        computed = true;
                        key_expr = self.parseAssignExpr(true);
                        self.expect(.rbracket);
                    } else if (isPropertyName(self.cur().kind)) {
                        key_tok = self.bump();
                    } else {
                        self.stats.errors += 1;
                        _ = self.bump();
                        break;
                    }

                    var val_pat: u32 = NONE;
                    var shorthand = false;
                    if (self.eat(.colon)) {
                        val_pat = self.parseBindingPattern();
                        if (self.eat(.eq)) {
                            const def = self.parseAssignExpr(true);
                            val_pat = self.ast.push(.{ .kind = .assign_pat, .a = val_pat, .b = def });
                        }
                    } else {
                        shorthand = true;
                        val_pat = self.ast.push(.{
                            .kind = .ident_pat,
                            .tok_start = key_tok.start,
                            .tok_len = key_tok.len,
                            .name_hash = key_tok.hash,
                        });
                        if (self.eat(.eq)) {
                            const def = self.parseAssignExpr(true);
                            val_pat = self.ast.push(.{ .kind = .assign_pat, .a = val_pat, .b = def });
                        }
                    }
                    const pnode = self.ast.push(.{
                        .kind = .prop_pat,
                        .flags = (@as(u8, @intFromBool(computed)) << 1) | @intFromBool(shorthand),
                        .tok_start = key_tok.start,
                        .tok_len = key_tok.len,
                        .name_hash = key_tok.hash,
                        .a = key_expr,
                        .b = val_pat,
                    });
                    if (cnt < props.len) {
                        props[cnt] = pnode;
                        cnt += 1;
                    }
                    if (!self.eat(.comma)) break;
                }
                self.expect(.rbrace);
                const ch = self.ast.pushChildren(props[0..cnt]);
                return self.ast.push(.{
                    .kind = .object_pat,
                    .child_start = ch.start,
                    .child_len = ch.len,
                });
            },
            else => {
                if (isIdentOrContextual(self.cur().kind)) {
                    const t = self.bump();
                    return self.ast.push(.{
                        .kind = .ident_pat,
                        .tok_start = t.start,
                        .tok_len = t.len,
                        .name_hash = t.hash,
                    });
                }
                self.stats.errors += 1;
                _ = self.bump();
                return NONE;
            },
        }
    }

    // -------------------------------------------------------------------------
    // Pratt Expression Parser + Arrow Function Cover Grammar Disambiguation
    // -------------------------------------------------------------------------

    fn parseExpr(self: *Parser, allow_in: bool) u32 {
        const first = self.parseAssignExpr(allow_in);
        if (self.cur().kind != .comma) return first;
        var items: [32]u32 = undefined;
        items[0] = first;
        var cnt: usize = 1;
        while (self.eat(.comma)) {
            const next_e = self.parseAssignExpr(allow_in);
            if (cnt < items.len) {
                items[cnt] = next_e;
                cnt += 1;
            }
        }
        const ch = self.ast.pushChildren(items[0..cnt]);
        return self.ast.push(.{
            .kind = .seq_expr,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseAssignExpr(self: *Parser, allow_in: bool) u32 {
        return self.parsePratt(1, allow_in);
    }

    /// Lookahead scanner: returns true iff current `(` begins an arrow function parameter list
    /// followed by `=>` with NO LineTerminator before `=>`!
    fn isParenArrowStart(self: *const Parser, start_pos: usize) bool {
        if (start_pos >= self.toks.len or self.toks[start_pos].kind != .lparen) return false;
        var depth: u32 = 0;
        var i = start_pos;
        while (i < self.toks.len) : (i += 1) {
            const k = self.toks[i].kind;
            if (k == .eof) return false;
            if (k == .lparen) {
                depth += 1;
            } else if (k == .rparen) {
                depth -= 1;
                if (depth == 0) {
                    const after = i + 1;
                    return after < self.toks.len and
                        self.toks[after].kind == .arrow and
                        !self.toks[after].had_newline_before;
                }
            }
        }
        return false;
    }

    fn parseArrowBody(self: *Parser, is_async: bool, params_start: u32, params_len: u16, allow_in: bool) u32 {
        self.expect(.arrow);
        self.stats.arrows_parsed += 1;
        var is_expr_body = false;
        const body = if (self.cur().kind == .lbrace)
            self.parseBlockStmt()
        else blk: {
            is_expr_body = true;
            break :blk self.parseAssignExpr(allow_in);
        };
        return self.ast.push(.{
            .kind = .arrow_func,
            .flags = @as(u8, @intFromBool(is_async)) | (@as(u8, @intFromBool(is_expr_body)) << 2),
            .a = body,
            .child_start = params_start,
            .child_len = params_len,
        });
    }

    fn parsePratt(self: *Parser, min_bp: u8, allow_in: bool) u32 {
        // Check for arrow functions before prefix parsing!
        // Case 1: `async (...) => ...` or `async ident => ...`
        if (self.cur().kind == .kw_async and !self.peekAt(1).had_newline_before) {
            if (self.peekAt(1).kind == .lparen and self.isParenArrowStart(self.pos + 1)) {
                _ = self.bump(); // 'async'
                const params = self.parseParamList();
                return self.parseArrowBody(true, params.start, params.len, allow_in);
            }
            if (isIdentOrContextual(self.peekAt(1).kind) and self.peekAt(2).kind == .arrow and !self.peekAt(2).had_newline_before) {
                _ = self.bump(); // 'async'
                const ptok = self.bump();
                const pid = self.ast.push(.{
                    .kind = .ident_pat,
                    .tok_start = ptok.start,
                    .tok_len = ptok.len,
                    .name_hash = ptok.hash,
                });
                const ch = self.ast.pushChildren(&[_]u32{pid});
                return self.parseArrowBody(true, ch.start, ch.len, allow_in);
            }
        }
        // Case 2: `(...) => ...`
        if (self.cur().kind == .lparen and self.isParenArrowStart(self.pos)) {
            const params = self.parseParamList();
            return self.parseArrowBody(false, params.start, params.len, allow_in);
        }
        // Case 3: `ident => ...` (with NO LineTerminator before `=>`)
        if (isIdentOrContextual(self.cur().kind) and self.peekAt(1).kind == .arrow and !self.peekAt(1).had_newline_before) {
            const ptok = self.bump();
            const pid = self.ast.push(.{
                .kind = .ident_pat,
                .tok_start = ptok.start,
                .tok_len = ptok.len,
                .name_hash = ptok.hash,
            });
            const ch = self.ast.pushChildren(&[_]u32{pid});
            return self.parseArrowBody(false, ch.start, ch.len, allow_in);
        }

        var lhs = self.parseUnaryExpr(allow_in);

        while (true) {
            const tok = self.cur();
            const bp = infixBP(tok.kind, allow_in) orelse break;
            if (bp.left < min_bp) break;

            // Ternary `cond ? then_e : else_e`
            if (tok.kind == .question) {
                _ = self.bump();
                const then_e = self.parseAssignExpr(true);
                self.expect(.colon);
                const else_e = self.parsePratt(bp.right, allow_in);
                lhs = self.ast.push(.{
                    .kind = .cond_expr,
                    .a = lhs,
                    .b = then_e,
                    .c = else_e,
                });
                continue;
            }

            const op = self.bump().kind;
            const rhs = self.parsePratt(bp.right, allow_in);
            const nkind: NodeKind = switch (op) {
                .eq,
                .plus_eq,
                .minus_eq,
                .star_eq,
                .star_star_eq,
                .slash_eq,
                .percent_eq,
                .shl_eq,
                .shr_eq,
                .ushr_eq,
                .amp_eq,
                .pipe_eq,
                .caret_eq,
                .and_and_eq,
                .or_or_eq,
                .nullish_eq,
                => .assign_expr,
                .and_and, .or_or, .nullish => .logical_expr,
                else => .binary_expr,
            };
            lhs = self.ast.push(.{
                .kind = nkind,
                .op = @intFromEnum(op),
                .a = lhs,
                .b = rhs,
            });
        }

        return lhs;
    }

    fn parseUnaryExpr(self: *Parser, allow_in: bool) u32 {
        switch (self.cur().kind) {
            .plus, .minus, .bang, .tilde, .kw_typeof, .kw_void, .kw_delete, .kw_await => {
                const op = self.bump().kind;
                const arg = self.parseUnaryExpr(allow_in);
                return self.ast.push(.{ .kind = .unary_expr, .op = @intFromEnum(op), .a = arg });
            },
            .plus_plus, .minus_minus => {
                const op = self.bump().kind;
                const arg = self.parseUnaryExpr(allow_in);
                return self.ast.push(.{
                    .kind = .update_expr,
                    .op = @intFromEnum(op),
                    .flags = 1, // prefix = true
                    .a = arg,
                });
            },
            else => {
                const lhs = self.parseLeftHandSideExpr();
                // Restricted production: `UpdateExpression [no LineTerminator here] ++ / --`
                if (self.cur().kind == .plus_plus or self.cur().kind == .minus_minus) {
                    if (!self.cur().had_newline_before) {
                        const op = self.bump().kind;
                        return self.ast.push(.{
                            .kind = .update_expr,
                            .op = @intFromEnum(op),
                            .flags = 0, // postfix
                            .a = lhs,
                        });
                    } else {
                        // ASI boundary! Next line's ++/-- is prefix on the following statement!
                        self.stats.asi_restricted_breaks += 1;
                    }
                }
                return lhs;
            },
        }
    }

    fn parseLeftHandSideExpr(self: *Parser) u32 {
        const expr = if (self.eat(.kw_new)) blk: {
            const callee = self.parseMemberBase();
            var args: [16]u32 = undefined;
            var acnt: usize = 0;
            if (self.cur().kind == .lparen) {
                acnt = self.parseArgList(&args);
            }
            const ch = self.ast.pushChildren(args[0..acnt]);
            break :blk self.ast.push(.{
                .kind = .new_expr,
                .a = callee,
                .child_start = ch.start,
                .child_len = ch.len,
            });
        } else self.parsePrimaryExpr();

        return self.parsePostfixChain(expr, true);
    }

    fn parseMemberBase(self: *Parser) u32 {
        const base = self.parsePrimaryExpr();
        return self.parsePostfixChain(base, false);
    }

    fn parsePostfixChain(self: *Parser, initial: u32, allow_calls: bool) u32 {
        var expr = initial;
        while (true) {
            switch (self.cur().kind) {
                .dot => {
                    _ = self.bump();
                    const prop = self.bump();
                    expr = self.ast.push(.{
                        .kind = .member_expr,
                        .flags = if (prop.kind == .private_ident) 8 else 0,
                        .tok_start = prop.start,
                        .tok_len = prop.len,
                        .name_hash = prop.hash,
                        .a = expr,
                    });
                },
                .question_dot => {
                    _ = self.bump();
                    if (self.cur().kind == .lparen and allow_calls) {
                        var args: [16]u32 = undefined;
                        const acnt = self.parseArgList(&args);
                        const ch = self.ast.pushChildren(args[0..acnt]);
                        expr = self.ast.push(.{
                            .kind = .call_expr,
                            .flags = 1, // optional call
                            .a = expr,
                            .child_start = ch.start,
                            .child_len = ch.len,
                        });
                    } else if (self.eat(.lbracket)) {
                        const idx = self.parseExpr(true);
                        self.expect(.rbracket);
                        expr = self.ast.push(.{
                            .kind = .member_expr,
                            .flags = 1 | 2, // optional + computed
                            .a = expr,
                            .b = idx,
                        });
                    } else {
                        const prop = self.bump();
                        expr = self.ast.push(.{
                            .kind = .member_expr,
                            .flags = 1, // optional
                            .tok_start = prop.start,
                            .tok_len = prop.len,
                            .name_hash = prop.hash,
                            .a = expr,
                        });
                    }
                },
                .lbracket => {
                    _ = self.bump();
                    const idx = self.parseExpr(true);
                    self.expect(.rbracket);
                    expr = self.ast.push(.{
                        .kind = .member_expr,
                        .flags = 2, // computed
                        .a = expr,
                        .b = idx,
                    });
                },
                .lparen => {
                    if (!allow_calls) break;
                    var args: [16]u32 = undefined;
                    const acnt = self.parseArgList(&args);
                    const ch = self.ast.pushChildren(args[0..acnt]);
                    expr = self.ast.push(.{
                        .kind = .call_expr,
                        .a = expr,
                        .child_start = ch.start,
                        .child_len = ch.len,
                    });
                },
                else => break,
            }
        }
        return expr;
    }

    fn parseArgList(self: *Parser, out: *[16]u32) usize {
        self.expect(.lparen);
        var cnt: usize = 0;
        while (self.cur().kind != .rparen and self.cur().kind != .eof) {
            const arg = if (self.eat(.ellipsis)) blk: {
                const inner = self.parseAssignExpr(true);
                break :blk self.ast.push(.{ .kind = .spread_elem, .a = inner });
            } else self.parseAssignExpr(true);
            if (cnt < out.len) {
                out[cnt] = arg;
                cnt += 1;
            }
            if (!self.eat(.comma)) break;
        }
        self.expect(.rparen);
        return cnt;
    }

    fn parsePrimaryExpr(self: *Parser) u32 {
        const t = self.cur();
        switch (t.kind) {
            .number => {
                _ = self.bump();
                return self.ast.push(.{
                    .kind = .num_lit,
                    .tok_start = t.start,
                    .tok_len = t.len,
                    .name_hash = t.hash,
                });
            },
            .string => {
                _ = self.bump();
                return self.ast.push(.{
                    .kind = .str_lit,
                    .tok_start = t.start,
                    .tok_len = t.len,
                    .name_hash = t.hash,
                });
            },
            .kw_true, .kw_false => {
                _ = self.bump();
                return self.ast.push(.{ .kind = .bool_lit, .op = @intFromBool(t.kind == .kw_true) });
            },
            .kw_null => {
                _ = self.bump();
                return self.ast.push(.{ .kind = .null_lit });
            },
            .kw_this => {
                _ = self.bump();
                return self.ast.push(.{ .kind = .this_expr });
            },
            .kw_super => {
                _ = self.bump();
                return self.ast.push(.{ .kind = .super_expr });
            },
            .template_no_sub => {
                _ = self.bump();
                self.stats.templates_parsed += 1;
                return self.ast.push(.{
                    .kind = .template_lit,
                    .tok_start = t.start,
                    .tok_len = t.len,
                    .name_hash = t.hash,
                });
            },
            .template_head => {
                const head = self.bump();
                self.stats.templates_parsed += 1;
                var parts: [24]u32 = undefined;
                var cnt: usize = 0;
                while (true) {
                    const expr = self.parseExpr(true);
                    if (cnt < parts.len) {
                        parts[cnt] = expr;
                        cnt += 1;
                    }
                    if (self.cur().kind == .template_middle) {
                        _ = self.bump();
                        continue;
                    }
                    if (self.cur().kind == .template_tail) {
                        _ = self.bump();
                    } else {
                        self.stats.errors += 1;
                    }
                    break;
                }
                const ch = self.ast.pushChildren(parts[0..cnt]);
                return self.ast.push(.{
                    .kind = .template_lit,
                    .tok_start = head.start,
                    .tok_len = head.len,
                    .name_hash = head.hash,
                    .child_start = ch.start,
                    .child_len = ch.len,
                });
            },
            .lparen => {
                _ = self.bump();
                const inner = self.parseExpr(true);
                self.expect(.rparen);
                return inner;
            },
            .lbracket => return self.parseArrayLit(),
            .lbrace => return self.parseObjectLit(),
            .kw_function => return self.parseFuncExpr(false),
            .kw_async => {
                if (self.peekAt(1).kind == .kw_function and !self.peekAt(1).had_newline_before) {
                    _ = self.bump();
                    return self.parseFuncExpr(true);
                }
                _ = self.bump();
                return self.ast.push(.{
                    .kind = .ident_expr,
                    .tok_start = t.start,
                    .tok_len = t.len,
                    .name_hash = t.hash,
                });
            },
            .kw_class => return self.parseClass(false),
            .private_ident => {
                _ = self.bump();
                return self.ast.push(.{
                    .kind = .private_ident_expr,
                    .tok_start = t.start,
                    .tok_len = t.len,
                    .name_hash = t.hash,
                });
            },
            else => {
                if (isIdentOrContextual(t.kind)) {
                    _ = self.bump();
                    return self.ast.push(.{
                        .kind = .ident_expr,
                        .tok_start = t.start,
                        .tok_len = t.len,
                        .name_hash = t.hash,
                    });
                }
                self.stats.errors += 1;
                _ = self.bump();
                return NONE;
            },
        }
    }

    fn parseFuncExpr(self: *Parser, is_async: bool) u32 {
        _ = self.bump(); // 'function'
        var name_tok = Token{};
        if (isIdentOrContextual(self.cur().kind)) {
            name_tok = self.bump();
        }
        const params = self.parseParamList();
        const body = self.parseBlockStmt();
        return self.ast.push(.{
            .kind = .func_expr,
            .flags = @intFromBool(is_async),
            .tok_start = name_tok.start,
            .tok_len = name_tok.len,
            .name_hash = name_tok.hash,
            .a = body,
            .child_start = params.start,
            .child_len = params.len,
        });
    }

    fn parseArrayLit(self: *Parser) u32 {
        _ = self.bump(); // '['
        var elems: [64]u32 = undefined;
        var cnt: usize = 0;
        while (self.cur().kind != .rbracket and self.cur().kind != .eof) {
            if (self.eat(.comma)) {
                if (cnt < elems.len) {
                    elems[cnt] = NONE;
                    cnt += 1;
                }
                continue;
            }
            const el = if (self.eat(.ellipsis)) blk: {
                const inner = self.parseAssignExpr(true);
                break :blk self.ast.push(.{ .kind = .spread_elem, .a = inner });
            } else self.parseAssignExpr(true);
            if (cnt < elems.len) {
                elems[cnt] = el;
                cnt += 1;
            }
            if (!self.eat(.comma)) break;
        }
        self.expect(.rbracket);
        const ch = self.ast.pushChildren(elems[0..cnt]);
        return self.ast.push(.{
            .kind = .array_lit,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }

    fn parseObjectLit(self: *Parser) u32 {
        _ = self.bump(); // '{'
        var props: [64]u32 = undefined;
        var cnt: usize = 0;
        while (self.cur().kind != .rbrace and self.cur().kind != .eof) {
            const before = self.pos;
            if (self.eat(.ellipsis)) {
                const inner = self.parseAssignExpr(true);
                const sp = self.ast.push(.{ .kind = .spread_elem, .a = inner });
                if (cnt < props.len) {
                    props[cnt] = sp;
                    cnt += 1;
                }
                if (!self.eat(.comma)) break;
                continue;
            }

            var computed = false;
            var key_tok = Token{};
            var key_expr: u32 = NONE;
            if (self.eat(.lbracket)) {
                computed = true;
                key_expr = self.parseAssignExpr(true);
                self.expect(.rbracket);
            } else if (isPropertyName(self.cur().kind)) {
                key_tok = self.bump();
            } else {
                self.stats.errors += 1;
                _ = self.bump();
                break;
            }

            var val: u32 = NONE;
            var shorthand = false;
            if (self.eat(.colon)) {
                val = self.parseAssignExpr(true);
            } else if (self.cur().kind == .lparen) {
                // Shorthand method `{ foo(a) { ... } }`
                const params = self.parseParamList();
                const body = self.parseBlockStmt();
                val = self.ast.push(.{
                    .kind = .func_expr,
                    .tok_start = key_tok.start,
                    .tok_len = key_tok.len,
                    .name_hash = key_tok.hash,
                    .a = body,
                    .child_start = params.start,
                    .child_len = params.len,
                });
            } else {
                // Shorthand property `{ x }` (or cover default `{ x = 1 }`)
                shorthand = true;
                val = self.ast.push(.{
                    .kind = .ident_expr,
                    .tok_start = key_tok.start,
                    .tok_len = key_tok.len,
                    .name_hash = key_tok.hash,
                });
                if (self.eat(.eq)) {
                    const def = self.parseAssignExpr(true);
                    val = self.ast.push(.{ .kind = .assign_pat, .a = val, .b = def });
                }
            }

            const pnode = self.ast.push(.{
                .kind = .object_prop,
                .flags = (@as(u8, @intFromBool(computed)) << 1) | @intFromBool(shorthand),
                .tok_start = key_tok.start,
                .tok_len = key_tok.len,
                .name_hash = key_tok.hash,
                .a = key_expr,
                .b = val,
            });
            if (cnt < props.len) {
                props[cnt] = pnode;
                cnt += 1;
            }
            if (!self.eat(.comma)) break;
            if (self.pos == before) _ = self.bump();
        }
        self.expect(.rbrace);
        const ch = self.ast.pushChildren(props[0..cnt]);
        return self.ast.push(.{
            .kind = .object_lit,
            .child_start = ch.start,
            .child_len = ch.len,
        });
    }
};
