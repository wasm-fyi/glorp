const std = @import("std");
const arena_mod = @import("arena.zig");
const objects = @import("objects.zig");
const bc = @import("bytecode.zig");

const Arena = arena_mod.Arena;
const PyVal = arena_mod.PyVal;
const PyStr = objects.PyStr;
const PyCode = objects.PyCode;
const Op = bc.Op;
const Instr = bc.Instr;
const CmpKind = bc.CmpKind;

const TokKind = enum(u8) {
    eof,
    newline,
    indent,
    dedent,
    ident,
    int_lit,
    str_lit,
    // Keywords
    kw_def,
    kw_class,
    kw_return,
    kw_if,
    kw_elif,
    kw_else,
    kw_while,
    kw_for,
    kw_in,
    kw_and,
    kw_or,
    kw_not,
    kw_is,
    kw_try,
    kw_except,
    kw_raise,
    kw_break,
    kw_continue,
    kw_pass,
    kw_true,
    kw_false,
    kw_none,
    // Punctuation & operators
    lparen,
    rparen,
    lbracket,
    rbracket,
    lbrace,
    rbrace,
    comma,
    colon,
    dot,
    plus,
    minus,
    star,
    starstar,
    slashslash,
    percent,
    amp,
    pipe,
    caret,
    tilde,
    lshift,
    rshift,
    eq,
    eqeq,
    bangeq,
    lt,
    le,
    gt,
    ge,
    pluseq,
    minuseq,
    stareq,
};

const Token = struct {
    kind: TokKind,
    start: usize,
    len: usize,
    int_val: i64 = 0,
};

const MAX_TOKENS = 8192;

const Lexer = struct {
    src: []const u8,
    pos: usize = 0,
    tokens: []Token,
    count: usize = 0,
    indent_stack: [64]usize = @splat(0),
    indent_depth: usize = 1,
    paren_depth: usize = 0,

    fn push(self: *Lexer, tok: Token) void {
        if (self.count < self.tokens.len) {
            self.tokens[self.count] = tok;
            self.count += 1;
        }
    }

    fn lexAll(self: *Lexer) []Token {
        var at_line_start = true;
        while (self.pos < self.src.len) {
            if (at_line_start and self.paren_depth == 0) {
                var spaces: usize = 0;
                var p = self.pos;
                while (p < self.src.len and self.src[p] == ' ') : (p += 1) {
                    spaces += 1;
                }
                if (p >= self.src.len) {
                    self.pos = p;
                    break;
                }
                if (self.src[p] == '\n' or self.src[p] == '\r') {
                    self.pos = p + 1;
                    continue;
                }
                if (self.src[p] == '#') {
                    while (p < self.src.len and self.src[p] != '\n') : (p += 1) {}
                    self.pos = p;
                    continue;
                }
                self.pos = p;
                at_line_start = false;
                const cur_indent = self.indent_stack[self.indent_depth - 1];
                if (spaces > cur_indent) {
                    if (self.indent_depth < 64) {
                        self.indent_stack[self.indent_depth] = spaces;
                        self.indent_depth += 1;
                    }
                    self.push(.{ .kind = .indent, .start = self.pos, .len = 0 });
                } else {
                    while (self.indent_depth > 1 and spaces < self.indent_stack[self.indent_depth - 1]) {
                        self.indent_depth -= 1;
                        self.push(.{ .kind = .dedent, .start = self.pos, .len = 0 });
                    }
                }
            }

            if (self.pos >= self.src.len) break;
            const c = self.src[self.pos];

            if (c == ' ' or c == '\t' or c == '\r') {
                self.pos += 1;
                continue;
            }
            if (c == '#') {
                while (self.pos < self.src.len and self.src[self.pos] != '\n') : (self.pos += 1) {}
                continue;
            }
            if (c == '\n') {
                self.pos += 1;
                if (self.paren_depth == 0) {
                    if (self.count > 0 and self.tokens[self.count - 1].kind != .newline and
                        self.tokens[self.count - 1].kind != .indent and
                        self.tokens[self.count - 1].kind != .dedent)
                    {
                        self.push(.{ .kind = .newline, .start = self.pos, .len = 1 });
                    }
                    at_line_start = true;
                }
                continue;
            }

            // String literal
            if (c == '"' or c == '\'') {
                const quote = c;
                self.pos += 1;
                const start = self.pos;
                while (self.pos < self.src.len and self.src[self.pos] != quote) : (self.pos += 1) {}
                const len = self.pos - start;
                if (self.pos < self.src.len) self.pos += 1;
                self.push(.{ .kind = .str_lit, .start = start, .len = len });
                continue;
            }

            // Integer literal
            if (c >= '0' and c <= '9') {
                const start = self.pos;
                var val: i64 = 0;
                if (c == '0' and self.pos + 1 < self.src.len and (self.src[self.pos + 1] == 'x' or self.src[self.pos + 1] == 'X')) {
                    self.pos += 2;
                    while (self.pos < self.src.len) {
                        const d = self.src[self.pos];
                        if (d >= '0' and d <= '9') {
                            val = (val << 4) | @as(i64, d - '0');
                        } else if (d >= 'a' and d <= 'f') {
                            val = (val << 4) | @as(i64, d - 'a' + 10);
                        } else if (d >= 'A' and d <= 'F') {
                            val = (val << 4) | @as(i64, d - 'A' + 10);
                        } else break;
                        self.pos += 1;
                    }
                } else {
                    while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') : (self.pos += 1) {
                        val = val *% 10 +% @as(i64, self.src[self.pos] - '0');
                    }
                }
                self.push(.{ .kind = .int_lit, .start = start, .len = self.pos - start, .int_val = val });
                continue;
            }

            // Identifier / keyword
            if ((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_') {
                const start = self.pos;
                while (self.pos < self.src.len) {
                    const ch = self.src[self.pos];
                    if ((ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or (ch >= '0' and ch <= '9') or ch == '_') {
                        self.pos += 1;
                    } else break;
                }
                const word = self.src[start..self.pos];
                const kind = keywordOrIdent(word);
                self.push(.{ .kind = kind, .start = start, .len = word.len });
                continue;
            }

            // Two-char operators
            const next: u8 = if (self.pos + 1 < self.src.len) self.src[self.pos + 1] else 0;
            if (c == '=' and next == '=') {
                self.push(.{ .kind = .eqeq, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '!' and next == '=') {
                self.push(.{ .kind = .bangeq, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '<' and next == '=') {
                self.push(.{ .kind = .le, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '>' and next == '=') {
                self.push(.{ .kind = .ge, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '<' and next == '<') {
                self.push(.{ .kind = .lshift, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '>' and next == '>') {
                self.push(.{ .kind = .rshift, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '*' and next == '*') {
                self.push(.{ .kind = .starstar, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '/' and next == '/') {
                self.push(.{ .kind = .slashslash, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '+' and next == '=') {
                self.push(.{ .kind = .pluseq, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '-' and next == '=') {
                self.push(.{ .kind = .minuseq, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }
            if (c == '*' and next == '=') {
                self.push(.{ .kind = .stareq, .start = self.pos, .len = 2 });
                self.pos += 2;
                continue;
            }

            // Single-char tokens
            const single: TokKind = switch (c) {
                '(' => blk: {
                    self.paren_depth += 1;
                    break :blk .lparen;
                },
                ')' => blk: {
                    if (self.paren_depth > 0) self.paren_depth -= 1;
                    break :blk .rparen;
                },
                '[' => blk: {
                    self.paren_depth += 1;
                    break :blk .lbracket;
                },
                ']' => blk: {
                    if (self.paren_depth > 0) self.paren_depth -= 1;
                    break :blk .rbracket;
                },
                '{' => blk: {
                    self.paren_depth += 1;
                    break :blk .lbrace;
                },
                '}' => blk: {
                    if (self.paren_depth > 0) self.paren_depth -= 1;
                    break :blk .rbrace;
                },
                ',' => .comma,
                ':' => .colon,
                '.' => .dot,
                '+' => .plus,
                '-' => .minus,
                '*' => .star,
                '/' => .slashslash,
                '%' => .percent,
                '&' => .amp,
                '|' => .pipe,
                '^' => .caret,
                '~' => .tilde,
                '=' => .eq,
                '<' => .lt,
                '>' => .gt,
                else => {
                    self.pos += 1;
                    continue;
                },
            };
            self.push(.{ .kind = single, .start = self.pos, .len = 1 });
            self.pos += 1;
        }

        if (self.count > 0 and self.tokens[self.count - 1].kind != .newline) {
            self.push(.{ .kind = .newline, .start = self.pos, .len = 0 });
        }
        while (self.indent_depth > 1) {
            self.indent_depth -= 1;
            self.push(.{ .kind = .dedent, .start = self.pos, .len = 0 });
        }
        self.push(.{ .kind = .eof, .start = self.pos, .len = 0 });
        return self.tokens[0..self.count];
    }
};

fn keywordOrIdent(w: []const u8) TokKind {
    if (std.mem.eql(u8, w, "def")) return .kw_def;
    if (std.mem.eql(u8, w, "class")) return .kw_class;
    if (std.mem.eql(u8, w, "return")) return .kw_return;
    if (std.mem.eql(u8, w, "if")) return .kw_if;
    if (std.mem.eql(u8, w, "elif")) return .kw_elif;
    if (std.mem.eql(u8, w, "else")) return .kw_else;
    if (std.mem.eql(u8, w, "while")) return .kw_while;
    if (std.mem.eql(u8, w, "for")) return .kw_for;
    if (std.mem.eql(u8, w, "in")) return .kw_in;
    if (std.mem.eql(u8, w, "and")) return .kw_and;
    if (std.mem.eql(u8, w, "or")) return .kw_or;
    if (std.mem.eql(u8, w, "not")) return .kw_not;
    if (std.mem.eql(u8, w, "is")) return .kw_is;
    if (std.mem.eql(u8, w, "try")) return .kw_try;
    if (std.mem.eql(u8, w, "except")) return .kw_except;
    if (std.mem.eql(u8, w, "raise")) return .kw_raise;
    if (std.mem.eql(u8, w, "break")) return .kw_break;
    if (std.mem.eql(u8, w, "continue")) return .kw_continue;
    if (std.mem.eql(u8, w, "pass")) return .kw_pass;
    if (std.mem.eql(u8, w, "True")) return .kw_true;
    if (std.mem.eql(u8, w, "False")) return .kw_false;
    if (std.mem.eql(u8, w, "None")) return .kw_none;
    return .ident;
}

const LoopCtx = struct {
    continue_pc: usize,
    break_patches: [32]usize = @splat(0),
    break_count: usize = 0,
    is_for_loop: bool = false,
};

const FuncScope = struct {
    is_module: bool,
    name: *PyStr,
    code: [4096]Instr = undefined,
    code_len: usize = 0,
    consts: [512]PyVal = undefined,
    consts_len: usize = 0,
    names: [256]*PyStr = undefined,
    names_len: usize = 0,
    locals: [128]*PyStr = undefined,
    locals_len: usize = 0,
    num_args: u16 = 0,
    loops: [16]LoopCtx = undefined,
    loop_depth: usize = 0,

    fn emit(self: *FuncScope, op: Op, arg: u24) usize {
        const idx = self.code_len;
        if (self.code_len < self.code.len) {
            self.code[self.code_len] = Instr.make(op, arg);
            self.code_len += 1;
        }
        return idx;
    }

    fn patch(self: *FuncScope, idx: usize, target: usize) void {
        self.code[idx].arg = @intCast(target);
    }

    fn addConst(self: *FuncScope, val: PyVal) u24 {
        for (self.consts[0..self.consts_len], 0..) |c, i| {
            if (c.tag == val.tag and c.payload == val.payload) return @intCast(i);
        }
        const idx = self.consts_len;
        self.consts[idx] = val;
        self.consts_len += 1;
        return @intCast(idx);
    }

    fn addName(self: *FuncScope, name: *PyStr) u24 {
        for (self.names[0..self.names_len], 0..) |n, i| {
            if (n == name) return @intCast(i);
        }
        const idx = self.names_len;
        self.names[idx] = name;
        self.names_len += 1;
        return @intCast(idx);
    }

    fn findLocal(self: *const FuncScope, name: *PyStr) ?u24 {
        for (self.locals[0..self.locals_len], 0..) |n, i| {
            if (n == name) return @intCast(i);
        }
        return null;
    }

    fn addLocal(self: *FuncScope, name: *PyStr) u24 {
        if (self.findLocal(name)) |idx| return idx;
        const idx = self.locals_len;
        self.locals[idx] = name;
        self.locals_len += 1;
        return @intCast(idx);
    }

    fn buildCode(self: *const FuncScope, arena: *Arena) *PyCode {
        const code_obj = arena.allocObj(PyCode, .code);
        const code_buf = arena.allocRaw(Instr, self.code_len);
        @memcpy(code_buf, self.code[0..self.code_len]);
        const const_buf = arena.allocRaw(PyVal, if (self.consts_len == 0) 1 else self.consts_len);
        if (self.consts_len > 0) @memcpy(const_buf[0..self.consts_len], self.consts[0..self.consts_len]);
        const name_buf = arena.allocRaw(*PyStr, if (self.names_len == 0) 1 else self.names_len);
        if (self.names_len > 0) @memcpy(name_buf[0..self.names_len], self.names[0..self.names_len]);

        code_obj.name = self.name;
        code_obj.code = code_buf.ptr;
        code_obj.code_len = self.code_len;
        code_obj.consts = const_buf.ptr;
        code_obj.consts_len = self.consts_len;
        code_obj.names = name_buf.ptr;
        code_obj.names_len = self.names_len;
        code_obj.num_locals = @intCast(self.locals_len);
        code_obj.num_args = self.num_args;
        code_obj.num_free = 0;
        code_obj.num_cells = 0;
        return code_obj;
    }
};

/// Single-pass Python-subset parser & bytecode compiler emitting PyCode objects into memory64.
pub const Compiler = struct {
    arena: *Arena,
    src: []const u8,
    tokens: []const Token,
    pos: usize = 0,
    scope: *FuncScope,

    pub fn compileModule(arena: *Arena, src: []const u8) *PyCode {
        const tok_buf = arena.allocRaw(Token, MAX_TOKENS);
        var lexer = Lexer{ .src = src, .tokens = tok_buf };
        const toks = lexer.lexAll();

        const mod_scope = arena.allocRaw(FuncScope, 1);
        mod_scope[0] = .{
            .is_module = true,
            .name = arena.internString("<module>"),
        };
        var comp = Compiler{
            .arena = arena,
            .src = src,
            .tokens = toks,
            .scope = &mod_scope[0],
        };
        while (comp.peek().kind != .eof) {
            if (comp.peek().kind == .newline) {
                _ = comp.advance();
                continue;
            }
            comp.parseStmt();
        }
        _ = comp.scope.emit(.halt, 0);
        return comp.scope.buildCode(arena);
    }

    inline fn peek(self: *const Compiler) Token {
        return self.tokens[self.pos];
    }

    inline fn peekAt(self: *const Compiler, delta: usize) Token {
        const idx = self.pos + delta;
        if (idx >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[idx];
    }

    inline fn advance(self: *Compiler) Token {
        const t = self.tokens[self.pos];
        if (self.pos + 1 < self.tokens.len) self.pos += 1;
        return t;
    }

    fn match(self: *Compiler, k: TokKind) bool {
        if (self.peek().kind == k) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn expect(self: *Compiler, k: TokKind) void {
        if (self.peek().kind == k) {
            _ = self.advance();
        }
    }

    fn tokText(self: *const Compiler, t: Token) []const u8 {
        return self.src[t.start .. t.start + t.len];
    }

    fn internTok(self: *Compiler, t: Token) *PyStr {
        return self.arena.internString(self.tokText(t));
    }

    fn emitLoadVar(self: *Compiler, name: *PyStr) void {
        if (!self.scope.is_module) {
            if (self.scope.findLocal(name)) |slot| {
                _ = self.scope.emit(.load_fast, slot);
                return;
            }
        }
        const ni = self.scope.addName(name);
        _ = self.scope.emit(.load_global, ni);
    }

    fn emitStoreVar(self: *Compiler, name: *PyStr) void {
        if (!self.scope.is_module) {
            const slot = self.scope.addLocal(name);
            _ = self.scope.emit(.store_fast, slot);
        } else {
            const ni = self.scope.addName(name);
            _ = self.scope.emit(.store_global, ni);
        }
    }

    fn parseBlock(self: *Compiler) void {
        self.expect(.colon);
        self.expect(.newline);
        self.expect(.indent);
        while (self.peek().kind != .dedent and self.peek().kind != .eof) {
            if (self.peek().kind == .newline) {
                _ = self.advance();
                continue;
            }
            self.parseStmt();
        }
        _ = self.match(.dedent);
    }

    fn parseStmt(self: *Compiler) void {
        switch (self.peek().kind) {
            .kw_def => self.parseDef(null),
            .kw_class => self.parseClass(),
            .kw_if => self.parseIf(),
            .kw_while => self.parseWhile(),
            .kw_for => self.parseFor(),
            .kw_try => self.parseTry(),
            .kw_return => {
                _ = self.advance();
                if (self.peek().kind == .newline or self.peek().kind == .eof or self.peek().kind == .dedent) {
                    const ci = self.scope.addConst(PyVal.NONE);
                    _ = self.scope.emit(.load_const, ci);
                } else {
                    self.parseExprOrTuple();
                }
                _ = self.scope.emit(.return_value, 0);
                _ = self.match(.newline);
            },
            .kw_raise => {
                _ = self.advance();
                if (self.peek().kind == .newline or self.peek().kind == .eof) {
                    const ci = self.scope.addConst(PyVal.fromInt(1));
                    _ = self.scope.emit(.load_const, ci);
                } else {
                    self.parseExpr();
                }
                _ = self.scope.emit(.raise_exc, 0);
                _ = self.match(.newline);
            },
            .kw_pass => {
                _ = self.advance();
                _ = self.match(.newline);
            },
            .kw_break => {
                _ = self.advance();
                if (self.scope.loop_depth > 0) {
                    const lp = &self.scope.loops[self.scope.loop_depth - 1];
                    if (lp.is_for_loop) {
                        _ = self.scope.emit(.pop_top, 0); // pop iterator
                    }
                    const j = self.scope.emit(.jump_abs, 0);
                    if (lp.break_count < lp.break_patches.len) {
                        lp.break_patches[lp.break_count] = j;
                        lp.break_count += 1;
                    }
                }
                _ = self.match(.newline);
            },
            .kw_continue => {
                _ = self.advance();
                if (self.scope.loop_depth > 0) {
                    const lp = &self.scope.loops[self.scope.loop_depth - 1];
                    _ = self.scope.emit(.jump_abs, @intCast(lp.continue_pc));
                }
                _ = self.match(.newline);
            },
            else => self.parseSimpleStmt(),
        }
    }

    fn parseDef(self: *Compiler, class_method_name_out: ?**PyStr) void {
        _ = self.advance(); // 'def'
        const name_tok = self.advance();
        const fn_name = self.internTok(name_tok);
        if (class_method_name_out) |out_ptr| out_ptr.* = fn_name;

        const fn_scope_buf = self.arena.allocRaw(FuncScope, 1);
        fn_scope_buf[0] = .{
            .is_module = false,
            .name = fn_name,
        };
        const child = &fn_scope_buf[0];

        self.expect(.lparen);
        var argc: u16 = 0;
        while (self.peek().kind != .rparen and self.peek().kind != .eof) {
            const ptok = self.advance();
            _ = child.addLocal(self.internTok(ptok));
            argc += 1;
            if (!self.match(.comma)) break;
        }
        self.expect(.rparen);
        child.num_args = argc;

        const saved = self.scope;
        self.scope = child;
        self.parseBlock();
        // Implicit `return None` at function end
        const none_ci = child.addConst(PyVal.NONE);
        _ = child.emit(.load_const, none_ci);
        _ = child.emit(.return_value, 0);
        const code_obj = child.buildCode(self.arena);
        self.scope = saved;

        const ci = self.scope.addConst(PyVal.fromObj(&code_obj.header));
        _ = self.scope.emit(.make_function, ci);
        if (class_method_name_out == null) {
            self.emitStoreVar(fn_name);
        }
    }

    fn parseClass(self: *Compiler) void {
        _ = self.advance(); // 'class'
        const cname_tok = self.advance();
        const cname = self.internTok(cname_tok);
        var has_base: u24 = 0;
        if (self.match(.lparen)) {
            if (self.peek().kind != .rparen) {
                self.parseExpr();
                has_base = 1;
            }
            self.expect(.rparen);
        }
        self.expect(.colon);
        self.expect(.newline);
        self.expect(.indent);

        var method_count: u24 = 0;
        while (self.peek().kind != .dedent and self.peek().kind != .eof) {
            if (self.peek().kind == .newline) {
                _ = self.advance();
                continue;
            }
            if (self.peek().kind == .kw_pass) {
                _ = self.advance();
                _ = self.match(.newline);
                continue;
            }
            if (self.peek().kind == .kw_def) {
                var mname: *PyStr = undefined;
                self.parseDef(&mname);
                // Push method name const, then rot_two so stack is (name, func)
                const nci = self.scope.addConst(PyVal.fromObj(&mname.header));
                _ = self.scope.emit(.load_const, nci);
                _ = self.scope.emit(.rot_two, 0);
                method_count += 1;
            } else {
                self.parseStmt();
            }
        }
        _ = self.match(.dedent);

        const cname_idx = self.scope.addName(cname);
        // Pack (cname_idx << 12) | (has_base << 11) | method_count
        const packed_arg: u24 = (cname_idx << 12) | (has_base << 11) | method_count;
        _ = self.scope.emit(.build_class, packed_arg);
        self.emitStoreVar(cname);
    }

    fn parseIf(self: *Compiler) void {
        _ = self.advance(); // 'if'
        var end_jumps: [32]usize = undefined;
        var end_count: usize = 0;

        self.parseExpr();
        var false_jmp = self.scope.emit(.pop_jump_if_false, 0);
        self.parseBlock();

        while (self.peek().kind == .kw_elif) {
            const ej = self.scope.emit(.jump_abs, 0);
            if (end_count < end_jumps.len) {
                end_jumps[end_count] = ej;
                end_count += 1;
            }
            self.scope.patch(false_jmp, self.scope.code_len);
            _ = self.advance(); // 'elif'
            self.parseExpr();
            false_jmp = self.scope.emit(.pop_jump_if_false, 0);
            self.parseBlock();
        }

        if (self.peek().kind == .kw_else) {
            const ej = self.scope.emit(.jump_abs, 0);
            if (end_count < end_jumps.len) {
                end_jumps[end_count] = ej;
                end_count += 1;
            }
            self.scope.patch(false_jmp, self.scope.code_len);
            _ = self.advance(); // 'else'
            self.parseBlock();
        } else {
            self.scope.patch(false_jmp, self.scope.code_len);
        }

        for (end_jumps[0..end_count]) |j| {
            self.scope.patch(j, self.scope.code_len);
        }
    }

    fn parseWhile(self: *Compiler) void {
        _ = self.advance(); // 'while'
        const start_pc = self.scope.code_len;
        self.parseExpr();
        const exit_jmp = self.scope.emit(.pop_jump_if_false, 0);

        const depth = self.scope.loop_depth;
        self.scope.loops[depth] = .{ .continue_pc = start_pc, .is_for_loop = false };
        self.scope.loop_depth += 1;

        self.parseBlock();
        _ = self.scope.emit(.jump_abs, @intCast(start_pc));

        const end_pc = self.scope.code_len;
        self.scope.patch(exit_jmp, end_pc);
        const lp = &self.scope.loops[depth];
        for (lp.break_patches[0..lp.break_count]) |bp| {
            self.scope.patch(bp, end_pc);
        }
        self.scope.loop_depth -= 1;
    }

    fn parseFor(self: *Compiler) void {
        _ = self.advance(); // 'for'
        // Target(s): `x` or `a, b`
        var targets: [8]*PyStr = undefined;
        var tcount: usize = 0;
        while (true) {
            const t = self.advance();
            if (tcount < 8) {
                targets[tcount] = self.internTok(t);
                tcount += 1;
            }
            if (!self.match(.comma)) break;
        }
        self.expect(.kw_in);
        self.parseExpr();
        _ = self.scope.emit(.get_iter, 0);

        const loop_pc = self.scope.code_len;
        const for_jmp = self.scope.emit(.for_iter, 0);
        if (tcount == 1) {
            self.emitStoreVar(targets[0]);
        } else {
            _ = self.scope.emit(.unpack_sequence, @intCast(tcount));
            for (targets[0..tcount]) |nm| {
                self.emitStoreVar(nm);
            }
        }

        const depth = self.scope.loop_depth;
        self.scope.loops[depth] = .{ .continue_pc = loop_pc, .is_for_loop = true };
        self.scope.loop_depth += 1;

        self.parseBlock();
        _ = self.scope.emit(.jump_abs, @intCast(loop_pc));

        const end_pc = self.scope.code_len;
        self.scope.patch(for_jmp, end_pc);
        const lp = &self.scope.loops[depth];
        for (lp.break_patches[0..lp.break_count]) |bp| {
            self.scope.patch(bp, end_pc);
        }
        self.scope.loop_depth -= 1;
    }

    fn parseTry(self: *Compiler) void {
        _ = self.advance(); // 'try'
        const setup_idx = self.scope.emit(.setup_except, 0);
        self.parseBlock();
        _ = self.scope.emit(.pop_except, 0);
        const end_jmp = self.scope.emit(.jump_abs, 0);

        self.scope.patch(setup_idx, self.scope.code_len);
        self.expect(.kw_except);
        // Optional exception variable binding: `except e:`
        if (self.peek().kind == .ident) {
            const ev = self.internTok(self.advance());
            self.emitStoreVar(ev);
        } else {
            _ = self.scope.emit(.pop_top, 0);
        }
        self.parseBlock();
        self.scope.patch(end_jmp, self.scope.code_len);
    }

    fn parseSimpleStmt(self: *Compiler) void {
        // Detect tuple assignment `a, b = expr`
        if (self.peek().kind == .ident and self.peekAt(1).kind == .comma) {
            var lhs: [8]*PyStr = undefined;
            var n: usize = 0;
            const save_pos = self.pos;
            var is_tuple_assign = false;
            while (self.peek().kind == .ident) {
                if (n < 8) {
                    lhs[n] = self.internTok(self.advance());
                    n += 1;
                }
                if (self.match(.comma)) continue;
                if (self.match(.eq)) {
                    is_tuple_assign = true;
                }
                break;
            }
            if (is_tuple_assign) {
                self.parseExprOrTuple();
                _ = self.scope.emit(.unpack_sequence, @intCast(n));
                for (lhs[0..n]) |nm| {
                    self.emitStoreVar(nm);
                }
                _ = self.match(.newline);
                return;
            }
            self.pos = save_pos;
        }

        // Detect simple variable assignment `x = expr` or `x += expr`
        if (self.peek().kind == .ident) {
            const k1 = self.peekAt(1).kind;
            if (k1 == .eq) {
                const name = self.internTok(self.advance());
                _ = self.advance(); // '='
                self.parseExprOrTuple();
                self.emitStoreVar(name);
                _ = self.match(.newline);
                return;
            } else if (k1 == .pluseq or k1 == .minuseq or k1 == .stareq) {
                const name = self.internTok(self.advance());
                const opk = self.advance().kind;
                self.emitLoadVar(name);
                self.parseExpr();
                _ = self.scope.emit(switch (opk) {
                    .pluseq => .binary_add,
                    .minuseq => .binary_sub,
                    .stareq => .binary_mul,
                    else => .binary_add,
                }, 0);
                self.emitStoreVar(name);
                _ = self.match(.newline);
                return;
            }
        }

        // General target: attribute or subscript assignment, or bare expression
        const start_pos = self.pos;
        const target_info = self.tryParseLValueTarget();
        if (target_info.kind != .none) {
            const opk = self.peek().kind;
            if (opk == .eq) {
                _ = self.advance();
                self.parseExprOrTuple();
                switch (target_info.kind) {
                    .attr => _ = self.scope.emit(.store_attr, target_info.attr_idx),
                    .subscr => _ = self.scope.emit(.store_subscr, 0),
                    .none => unreachable,
                }
                _ = self.match(.newline);
                return;
            } else if (opk == .pluseq or opk == .minuseq or opk == .stareq) {
                // Re-parse clean: load target, apply op, store target
                self.pos = start_pos;
                self.scope.code_len = target_info.saved_code_len;
                const tgt2 = self.tryParseLValueTarget();
                _ = self.advance(); // +=/-=/*=
                // For `obj.attr += rhs`: duplicate obj, load attr, rhs, add, store_attr
                // For `obj[key] += rhs`: re-evaluate cleanly via helper
                if (tgt2.kind == .attr) {
                    _ = self.scope.emit(.dup_top, 0);
                    _ = self.scope.emit(.load_attr, tgt2.attr_idx);
                    self.parseExpr();
                    _ = self.scope.emit(switch (opk) {
                        .pluseq => .binary_add,
                        .minuseq => .binary_sub,
                        .stareq => .binary_mul,
                        else => .binary_add,
                    }, 0);
                    _ = self.scope.emit(.store_attr, tgt2.attr_idx);
                    _ = self.match(.newline);
                    return;
                } else {
                    // For subscr += rhs: roll back and compile obj[key] = obj[key] + rhs
                    const rhs_pos = self.pos;
                    self.pos = start_pos;
                    self.scope.code_len = target_info.saved_code_len;
                    const t_load = self.tryParseLValueTarget();
                    _ = t_load;
                    // Now stack has (obj, key). Re-emit load by parsing expression at start_pos:
                    const after_lhs = self.pos;
                    _ = after_lhs;
                    self.pos = start_pos;
                    self.parsePostfix(); // leaves obj[key] on stack
                    self.pos = rhs_pos;
                    self.parseExpr();
                    _ = self.scope.emit(switch (opk) {
                        .pluseq => .binary_add,
                        .minuseq => .binary_sub,
                        .stareq => .binary_mul,
                        else => .binary_add,
                    }, 0);
                    _ = self.scope.emit(.store_subscr, 0);
                    _ = self.match(.newline);
                    return;
                }
            } else {
                // Not an assignment -> roll back and parse normal expression
                self.pos = start_pos;
                self.scope.code_len = target_info.saved_code_len;
            }
        }

        self.parseExpr();
        _ = self.scope.emit(.pop_top, 0);
        _ = self.match(.newline);
    }

    const LValueKind = enum { none, attr, subscr };
    const LValueInfo = struct {
        kind: LValueKind = .none,
        attr_idx: u24 = 0,
        saved_code_len: usize = 0,
    };

    fn tryParseLValueTarget(self: *Compiler) LValueInfo {
        const saved_pos = self.pos;
        const saved_code = self.scope.code_len;
        if (self.peek().kind != .ident) return .{};

        const name = self.internTok(self.advance());
        self.emitLoadVar(name);

        var last_kind: LValueKind = .none;
        var last_attr: u24 = 0;

        while (true) {
            if (self.peek().kind == .dot) {
                if (last_kind == .attr) {
                    _ = self.scope.emit(.load_attr, last_attr);
                } else if (last_kind == .subscr) {
                    _ = self.scope.emit(.binary_subscr, 0);
                }
                _ = self.advance(); // '.'
                const aname = self.internTok(self.advance());
                last_attr = self.scope.addName(aname);
                last_kind = .attr;
            } else if (self.peek().kind == .lbracket) {
                if (last_kind == .attr) {
                    _ = self.scope.emit(.load_attr, last_attr);
                } else if (last_kind == .subscr) {
                    _ = self.scope.emit(.binary_subscr, 0);
                }
                _ = self.advance(); // '['
                self.parseExpr();
                self.expect(.rbracket);
                last_kind = .subscr;
            } else {
                break;
            }
        }

        if (last_kind != .none and (self.peek().kind == .eq or self.peek().kind == .pluseq or self.peek().kind == .minuseq or self.peek().kind == .stareq)) {
            return .{ .kind = last_kind, .attr_idx = last_attr, .saved_code_len = saved_code };
        }
        self.pos = saved_pos;
        self.scope.code_len = saved_code;
        return .{};
    }

    fn parseExprOrTuple(self: *Compiler) void {
        self.parseExpr();
        if (self.peek().kind == .comma) {
            var count: u24 = 1;
            while (self.match(.comma)) {
                if (self.peek().kind == .newline or self.peek().kind == .eof or self.peek().kind == .rparen) break;
                self.parseExpr();
                count += 1;
            }
            _ = self.scope.emit(.build_tuple, count);
        }
    }

    fn parseExpr(self: *Compiler) void {
        self.parseOr();
    }

    fn parseOr(self: *Compiler) void {
        self.parseAnd();
        while (self.match(.kw_or)) {
            const j = self.scope.emit(.jump_if_true_or_pop, 0);
            self.parseAnd();
            self.scope.patch(j, self.scope.code_len);
        }
    }

    fn parseAnd(self: *Compiler) void {
        self.parseNot();
        while (self.match(.kw_and)) {
            const j = self.scope.emit(.jump_if_false_or_pop, 0);
            self.parseNot();
            self.scope.patch(j, self.scope.code_len);
        }
    }

    fn parseNot(self: *Compiler) void {
        if (self.match(.kw_not)) {
            self.parseNot();
            _ = self.scope.emit(.unary_not, 0);
            return;
        }
        self.parseComparison();
    }

    fn parseComparison(self: *Compiler) void {
        self.parseBitOr();
        while (true) {
            const cmp: ?CmpKind = switch (self.peek().kind) {
                .eqeq => .eq,
                .bangeq => .ne,
                .lt => .lt,
                .le => .le,
                .gt => .gt,
                .ge => .ge,
                .kw_in => .in_op,
                .kw_is => .is_op,
                .kw_not => blk: {
                    if (self.peekAt(1).kind == .kw_in) {
                        _ = self.advance();
                        break :blk .not_in;
                    }
                    break :blk null;
                },
                else => null,
            };
            if (cmp) |c| {
                _ = self.advance();
                self.parseBitOr();
                _ = self.scope.emit(.compare_op, @intFromEnum(c));
            } else break;
        }
    }

    fn parseBitOr(self: *Compiler) void {
        self.parseBitXor();
        while (self.match(.pipe)) {
            self.parseBitXor();
            _ = self.scope.emit(.binary_or, 0);
        }
    }

    fn parseBitXor(self: *Compiler) void {
        self.parseBitAnd();
        while (self.match(.caret)) {
            self.parseBitAnd();
            _ = self.scope.emit(.binary_xor, 0);
        }
    }

    fn parseBitAnd(self: *Compiler) void {
        self.parseShift();
        while (self.match(.amp)) {
            self.parseShift();
            _ = self.scope.emit(.binary_and, 0);
        }
    }

    fn parseShift(self: *Compiler) void {
        self.parseAddSub();
        while (self.peek().kind == .lshift or self.peek().kind == .rshift) {
            const k = self.advance().kind;
            self.parseAddSub();
            _ = self.scope.emit(if (k == .lshift) .binary_lshift else .binary_rshift, 0);
        }
    }

    fn parseAddSub(self: *Compiler) void {
        self.parseMulDiv();
        while (self.peek().kind == .plus or self.peek().kind == .minus) {
            const k = self.advance().kind;
            self.parseMulDiv();
            _ = self.scope.emit(if (k == .plus) .binary_add else .binary_sub, 0);
        }
    }

    fn parseMulDiv(self: *Compiler) void {
        self.parseUnary();
        while (self.peek().kind == .star or self.peek().kind == .slashslash or self.peek().kind == .percent) {
            const k = self.advance().kind;
            self.parseUnary();
            _ = self.scope.emit(switch (k) {
                .star => .binary_mul,
                .slashslash => .binary_floor_div,
                .percent => .binary_mod,
                else => .binary_mul,
            }, 0);
        }
    }

    fn parseUnary(self: *Compiler) void {
        if (self.match(.minus)) {
            self.parseUnary();
            _ = self.scope.emit(.unary_neg, 0);
            return;
        }
        if (self.match(.tilde)) {
            self.parseUnary();
            _ = self.scope.emit(.unary_invert, 0);
            return;
        }
        self.parsePower();
    }

    fn parsePower(self: *Compiler) void {
        self.parsePostfix();
        if (self.match(.starstar)) {
            self.parseUnary();
            _ = self.scope.emit(.binary_pow, 0);
        }
    }

    fn parsePostfix(self: *Compiler) void {
        self.parsePrimary();
        while (true) {
            if (self.match(.lparen)) {
                var argc: u24 = 0;
                while (self.peek().kind != .rparen and self.peek().kind != .eof) {
                    self.parseExpr();
                    argc += 1;
                    if (!self.match(.comma)) break;
                }
                self.expect(.rparen);
                _ = self.scope.emit(.call_function, argc);
            } else if (self.match(.dot)) {
                const aname = self.internTok(self.advance());
                const ni = self.scope.addName(aname);
                if (self.match(.lparen)) {
                    var argc: u24 = 0;
                    while (self.peek().kind != .rparen and self.peek().kind != .eof) {
                        self.parseExpr();
                        argc += 1;
                        if (!self.match(.comma)) break;
                    }
                    self.expect(.rparen);
                    _ = self.scope.emit(.call_method, (ni << 8) | argc);
                } else {
                    _ = self.scope.emit(.load_attr, ni);
                }
            } else if (self.match(.lbracket)) {
                // Support both indexing `a[i]` and slicing `a[start:stop]`
                if (self.peek().kind == .colon) {
                    const ci = self.scope.addConst(PyVal.NONE);
                    _ = self.scope.emit(.load_const, ci);
                    _ = self.advance(); // ':'
                    if (self.peek().kind == .rbracket) {
                        _ = self.scope.emit(.load_const, ci);
                    } else {
                        self.parseExpr();
                    }
                    self.expect(.rbracket);
                    _ = self.scope.emit(.slice_op, 0);
                } else {
                    self.parseExpr();
                    if (self.match(.colon)) {
                        if (self.peek().kind == .rbracket) {
                            const ci = self.scope.addConst(PyVal.NONE);
                            _ = self.scope.emit(.load_const, ci);
                        } else {
                            self.parseExpr();
                        }
                        self.expect(.rbracket);
                        _ = self.scope.emit(.slice_op, 0);
                    } else {
                        self.expect(.rbracket);
                        _ = self.scope.emit(.binary_subscr, 0);
                    }
                }
            } else {
                break;
            }
        }
    }

    fn parsePrimary(self: *Compiler) void {
        const t = self.peek();
        switch (t.kind) {
            .int_lit => {
                _ = self.advance();
                const ci = self.scope.addConst(PyVal.fromInt(t.int_val));
                _ = self.scope.emit(.load_const, ci);
            },
            .str_lit => {
                _ = self.advance();
                const s = self.arena.internString(self.tokText(t));
                const ci = self.scope.addConst(PyVal.fromObj(&s.header));
                _ = self.scope.emit(.load_const, ci);
            },
            .kw_true => {
                _ = self.advance();
                const ci = self.scope.addConst(PyVal.TRUE);
                _ = self.scope.emit(.load_const, ci);
            },
            .kw_false => {
                _ = self.advance();
                const ci = self.scope.addConst(PyVal.FALSE);
                _ = self.scope.emit(.load_const, ci);
            },
            .kw_none => {
                _ = self.advance();
                const ci = self.scope.addConst(PyVal.NONE);
                _ = self.scope.emit(.load_const, ci);
            },
            .ident => {
                _ = self.advance();
                const name = self.internTok(t);
                self.emitLoadVar(name);
            },
            .lparen => {
                _ = self.advance();
                if (self.match(.rparen)) {
                    _ = self.scope.emit(.build_tuple, 0);
                    return;
                }
                self.parseExpr();
                if (self.match(.comma)) {
                    var count: u24 = 1;
                    while (self.peek().kind != .rparen and self.peek().kind != .eof) {
                        self.parseExpr();
                        count += 1;
                        if (!self.match(.comma)) break;
                    }
                    self.expect(.rparen);
                    _ = self.scope.emit(.build_tuple, count);
                } else {
                    self.expect(.rparen);
                }
            },
            .lbracket => {
                _ = self.advance();
                var count: u24 = 0;
                while (self.peek().kind != .rbracket and self.peek().kind != .eof) {
                    self.parseExpr();
                    count += 1;
                    if (!self.match(.comma)) break;
                }
                self.expect(.rbracket);
                _ = self.scope.emit(.build_list, count);
            },
            .lbrace => {
                _ = self.advance();
                var pairs: u24 = 0;
                while (self.peek().kind != .rbrace and self.peek().kind != .eof) {
                    self.parseExpr();
                    self.expect(.colon);
                    self.parseExpr();
                    pairs += 1;
                    if (!self.match(.comma)) break;
                }
                self.expect(.rbrace);
                _ = self.scope.emit(.build_map, pairs);
            },
            else => {
                _ = self.advance();
                const ci = self.scope.addConst(PyVal.NONE);
                _ = self.scope.emit(.load_const, ci);
            },
        }
    }
};
