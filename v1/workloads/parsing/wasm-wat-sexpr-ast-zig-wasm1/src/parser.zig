const std = @import("std");
const lexer = @import("lexer.zig");
const opcodes = @import("opcodes.zig");

pub const ValType = opcodes.ValType;
pub const Opcode = opcodes.Opcode;

pub const FuncType = struct {
    id: ?[]const u8 = null,
    params: [16]ValType = undefined,
    param_count: u8 = 0,
    results: [8]ValType = undefined,
    result_count: u8 = 0,
};

pub const LinearInstr = struct {
    op: Opcode,
    imm_u32: u32 = 0,
    imm_u32_b: u32 = 0,
    imm_i64: i64 = 0,
    imm_f64: f64 = 0.0,
    block_result_count: u8 = 0,
    block_result0: ValType = .void_type,
};

pub const FuncDef = struct {
    id: ?[]const u8 = null,
    type_idx: u32 = 0,
    local_types: [32]ValType = undefined,
    local_count: u32 = 0,
    instr_start: u32 = 0,
    instr_len: u32 = 0,
    exported_name: ?[]const u8 = null,
};

pub const DataSeg = struct {
    offset: u32 = 0,
    decoded_len: u32 = 0,
    hash: u64 = 0,
};

pub const ElemSeg = struct {
    table_idx: u32 = 0,
    offset: u32 = 0,
    func_indices: [32]u32 = undefined,
    func_count: u32 = 0,
};

pub const GlobalDef = struct {
    id: ?[]const u8 = null,
    val_type: ValType = .i32,
    mutable: bool = false,
    init_i64: i64 = 0,
};

pub const ExportDef = struct {
    name: []const u8,
    kind: u8, // 0=func, 1=table, 2=mem, 3=global
    index: u32,
};

pub const SymbolEntry = struct {
    name: []const u8,
    index: u32,
};

pub const WatModule = struct {
    types: std.ArrayListUnmanaged(FuncType) = .empty,
    funcs: std.ArrayListUnmanaged(FuncDef) = .empty,
    globals: std.ArrayListUnmanaged(GlobalDef) = .empty,
    exports: std.ArrayListUnmanaged(ExportDef) = .empty,
    data_segs: std.ArrayListUnmanaged(DataSeg) = .empty,
    elem_segs: std.ArrayListUnmanaged(ElemSeg) = .empty,
    instrs: std.ArrayListUnmanaged(LinearInstr) = .empty,

    func_syms: std.ArrayListUnmanaged(SymbolEntry) = .empty,
    type_syms: std.ArrayListUnmanaged(SymbolEntry) = .empty,
    global_syms: std.ArrayListUnmanaged(SymbolEntry) = .empty,
    table_count: u32 = 0,
    mem_pages_min: u32 = 0,
    start_func: ?u32 = null,
    folded_nodes_unfolded: u32 = 0,
};

pub const ParseError = error{
    UnexpectedToken,
    UnknownMnemonic,
    UnknownSymbol,
    InvalidNumber,
    TooManyLocals,
    OutOfMemory,
};

const LocalSym = struct {
    name: ?[]const u8,
    vt: ValType,
};

pub const Parser = struct {
    alloc: std.mem.Allocator,
    lex: lexer.Lexer,
    cur: lexer.Token,
    mod: WatModule,

    local_syms: [64]LocalSym = undefined,
    local_count: u32 = 0,
    label_stack: [64]?[]const u8 = undefined,
    label_depth: u32 = 0,

    pub fn init(alloc: std.mem.Allocator, src: []const u8) Parser {
        var lx = lexer.Lexer.init(src);
        const first = lx.next();
        return .{
            .alloc = alloc,
            .lex = lx,
            .cur = first,
            .mod = .{},
        };
    }

    fn advance(self: *Parser) lexer.Token {
        const prev = self.cur;
        self.cur = self.lex.next();
        return prev;
    }

    fn text(self: *const Parser, tok: lexer.Token) []const u8 {
        return self.lex.lexeme(tok);
    }

    fn expectKind(self: *Parser, k: lexer.TokKind) ParseError!lexer.Token {
        if (self.cur.kind != k) return error.UnexpectedToken;
        return self.advance();
    }

    fn isKw(self: *const Parser, s: []const u8) bool {
        return self.cur.kind == .keyword and std.mem.eql(u8, self.text(self.cur), s);
    }

    pub fn parseModule(self: *Parser) ParseError!WatModule {
        _ = try self.expectKind(.lparen);
        if (!self.isKw("module")) return error.UnexpectedToken;
        _ = self.advance();
        if (self.cur.kind == .id) _ = self.advance();

        while (self.cur.kind == .lparen) {
            _ = self.advance();
            const kw_tok = try self.expectKind(.keyword);
            const kw = self.text(kw_tok);

            if (std.mem.eql(u8, kw, "type")) {
                try self.parseTypeDef();
            } else if (std.mem.eql(u8, kw, "func")) {
                try self.parseFuncDef();
            } else if (std.mem.eql(u8, kw, "table")) {
                try self.parseTableDef();
            } else if (std.mem.eql(u8, kw, "memory")) {
                try self.parseMemoryDef();
            } else if (std.mem.eql(u8, kw, "global")) {
                try self.parseGlobalDef();
            } else if (std.mem.eql(u8, kw, "export")) {
                try self.parseModuleExport();
            } else if (std.mem.eql(u8, kw, "elem")) {
                try self.parseElemSeg();
            } else if (std.mem.eql(u8, kw, "data")) {
                try self.parseDataSeg();
            } else if (std.mem.eql(u8, kw, "start")) {
                const idx = try self.parseIndexOrSym(&self.mod.func_syms);
                self.mod.start_func = idx;
                _ = try self.expectKind(.rparen);
            } else if (std.mem.eql(u8, kw, "import")) {
                try self.parseImportDef();
            } else {
                try self.skipBalanced();
            }
        }
        _ = try self.expectKind(.rparen);
        if (self.cur.kind != .eof) return error.UnexpectedToken;
        return self.mod;
    }

    fn skipBalanced(self: *Parser) ParseError!void {
        var depth: u32 = 1;
        while (depth > 0) {
            if (self.cur.kind == .eof or self.cur.kind == .err) return error.UnexpectedToken;
            if (self.cur.kind == .lparen) depth += 1 else if (self.cur.kind == .rparen) depth -= 1;
            _ = self.advance();
        }
    }

    fn internOrFindType(self: *Parser, ft: FuncType) ParseError!u32 {
        for (self.mod.types.items, 0..) |existing, i| {
            if (existing.param_count == ft.param_count and existing.result_count == ft.result_count) {
                var same = true;
                for (0..ft.param_count) |p| {
                    if (existing.params[p] != ft.params[p]) same = false;
                }
                for (0..ft.result_count) |r| {
                    if (existing.results[r] != ft.results[r]) same = false;
                }
                if (same and existing.id == null) return @intCast(i);
            }
        }
        const idx: u32 = @intCast(self.mod.types.items.len);
        try self.mod.types.append(self.alloc, ft);
        if (ft.id) |name| {
            try self.mod.type_syms.append(self.alloc, .{ .name = name, .index = idx });
        }
        return idx;
    }

    fn parseTypeDef(self: *Parser) ParseError!void {
        var ft = FuncType{};
        if (self.cur.kind == .id) {
            ft.id = self.text(self.advance());
        }
        _ = try self.expectKind(.lparen);
        if (!self.isKw("func")) return error.UnexpectedToken;
        _ = self.advance();
        while (self.cur.kind == .lparen) {
            _ = self.advance();
            if (self.isKw("param")) {
                _ = self.advance();
                if (self.cur.kind == .id) _ = self.advance();
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (ft.param_count < 16) {
                        ft.params[ft.param_count] = vt;
                        ft.param_count += 1;
                    }
                }
            } else if (self.isKw("result")) {
                _ = self.advance();
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (ft.result_count < 8) {
                        ft.results[ft.result_count] = vt;
                        ft.result_count += 1;
                    }
                }
            } else {
                return error.UnexpectedToken;
            }
            _ = try self.expectKind(.rparen);
        }
        _ = try self.expectKind(.rparen); // end (func ...)
        _ = try self.expectKind(.rparen); // end (type ...)
        const idx: u32 = @intCast(self.mod.types.items.len);
        try self.mod.types.append(self.alloc, ft);
        if (ft.id) |name| {
            try self.mod.type_syms.append(self.alloc, .{ .name = name, .index = idx });
        }
    }

    fn parseImportDef(self: *Parser) ParseError!void {
        _ = try self.expectKind(.string);
        _ = try self.expectKind(.string);
        _ = try self.expectKind(.lparen);
        if (self.isKw("func")) {
            _ = self.advance();
            var id_name: ?[]const u8 = null;
            if (self.cur.kind == .id) id_name = self.text(self.advance());
            var ft = FuncType{};
            while (self.cur.kind == .lparen) {
                _ = self.advance();
                if (self.isKw("param")) {
                    _ = self.advance();
                    if (self.cur.kind == .id) _ = self.advance();
                    while (self.cur.kind == .keyword) {
                        const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                        ft.params[ft.param_count] = vt;
                        ft.param_count += 1;
                    }
                } else if (self.isKw("result")) {
                    _ = self.advance();
                    while (self.cur.kind == .keyword) {
                        const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                        ft.results[ft.result_count] = vt;
                        ft.result_count += 1;
                    }
                } else {
                    try self.skipBalanced();
                    continue;
                }
                _ = try self.expectKind(.rparen);
            }
            _ = try self.expectKind(.rparen);
            const tidx = try self.internOrFindType(ft);
            const fidx: u32 = @intCast(self.mod.funcs.items.len);
            try self.mod.funcs.append(self.alloc, .{ .id = id_name, .type_idx = tidx });
            if (id_name) |nm| try self.mod.func_syms.append(self.alloc, .{ .name = nm, .index = fidx });
        } else {
            try self.skipBalanced();
        }
        _ = try self.expectKind(.rparen);
    }

    fn parseFuncDef(self: *Parser) ParseError!void {
        var fdef = FuncDef{};
        if (self.cur.kind == .id) {
            fdef.id = self.text(self.advance());
        }
        const fidx: u32 = @intCast(self.mod.funcs.items.len);
        if (fdef.id) |nm| {
            try self.mod.func_syms.append(self.alloc, .{ .name = nm, .index = fidx });
        }

        self.local_count = 0;
        self.label_depth = 0;
        var ft = FuncType{};
        var explicit_type: ?u32 = null;

        // Parse header clauses: (export ...), (type ...), (param ...), (result ...), (local ...)
        while (self.cur.kind == .lparen) {
            // Peek inside '(' without consuming if it's a folded instruction!
            const saved_lex = self.lex;
            const saved_cur = self.cur;
            _ = self.advance();
            if (self.isKw("export")) {
                _ = self.advance();
                const ename = self.text(try self.expectKind(.string));
                fdef.exported_name = ename;
                try self.mod.exports.append(self.alloc, .{ .name = ename, .kind = 0, .index = fidx });
                _ = try self.expectKind(.rparen);
            } else if (self.isKw("type")) {
                _ = self.advance();
                explicit_type = try self.parseIndexOrSym(&self.mod.type_syms);
                _ = try self.expectKind(.rparen);
            } else if (self.isKw("param")) {
                _ = self.advance();
                var pname: ?[]const u8 = null;
                if (self.cur.kind == .id) pname = self.text(self.advance());
                var first = true;
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (self.local_count >= 64) return error.TooManyLocals;
                    self.local_syms[self.local_count] = .{ .name = if (first) pname else null, .vt = vt };
                    self.local_count += 1;
                    if (ft.param_count < 16) {
                        ft.params[ft.param_count] = vt;
                        ft.param_count += 1;
                    }
                    first = false;
                }
                _ = try self.expectKind(.rparen);
            } else if (self.isKw("result")) {
                _ = self.advance();
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (ft.result_count < 8) {
                        ft.results[ft.result_count] = vt;
                        ft.result_count += 1;
                    }
                }
                _ = try self.expectKind(.rparen);
            } else if (self.isKw("local")) {
                _ = self.advance();
                var lname: ?[]const u8 = null;
                if (self.cur.kind == .id) lname = self.text(self.advance());
                var first = true;
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (self.local_count >= 64) return error.TooManyLocals;
                    self.local_syms[self.local_count] = .{ .name = if (first) lname else null, .vt = vt };
                    self.local_count += 1;
                    if (fdef.local_count < 32) {
                        fdef.local_types[fdef.local_count] = vt;
                        fdef.local_count += 1;
                    }
                    first = false;
                }
                _ = try self.expectKind(.rparen);
            } else {
                // Folded instruction in function body! Restore and break to body loop
                self.lex = saved_lex;
                self.cur = saved_cur;
                break;
            }
        }

        fdef.type_idx = explicit_type orelse try self.internOrFindType(ft);
        fdef.instr_start = @intCast(self.mod.instrs.items.len);

        while (self.cur.kind != .rparen) {
            if (self.cur.kind == .lparen) {
                try self.parseFoldedExpr();
            } else if (self.cur.kind == .keyword) {
                try self.parseLinearInstr();
            } else {
                return error.UnexpectedToken;
            }
        }
        try self.mod.instrs.append(self.alloc, .{ .op = .end });
        fdef.instr_len = @intCast(self.mod.instrs.items.len - fdef.instr_start);
        _ = try self.expectKind(.rparen);
        try self.mod.funcs.append(self.alloc, fdef);
    }

    fn parseFoldedExpr(self: *Parser) ParseError!void {
        _ = try self.expectKind(.lparen);
        self.mod.folded_nodes_unfolded += 1;
        const kw_tok = try self.expectKind(.keyword);
        const kw = self.text(kw_tok);

        if (std.mem.eql(u8, kw, "block") or std.mem.eql(u8, kw, "loop")) {
            const op: Opcode = if (kw[0] == 'b') .block else .loop;
            var lbl: ?[]const u8 = null;
            if (self.cur.kind == .id) lbl = self.text(self.advance());
            const bt = try self.parseBlockType();
            self.label_stack[self.label_depth] = lbl;
            self.label_depth += 1;
            try self.mod.instrs.append(self.alloc, .{
                .op = op,
                .block_result_count = bt.count,
                .block_result0 = bt.first,
            });
            while (self.cur.kind != .rparen) {
                if (self.cur.kind == .lparen) {
                    try self.parseFoldedExpr();
                } else {
                    try self.parseLinearInstr();
                }
            }
            self.label_depth -= 1;
            try self.mod.instrs.append(self.alloc, .{ .op = .end });
            _ = try self.expectKind(.rparen);
            return;
        }

        if (std.mem.eql(u8, kw, "if")) {
            var lbl: ?[]const u8 = null;
            if (self.cur.kind == .id) lbl = self.text(self.advance());
            const bt = try self.parseBlockType();
            // Folded condition expressions come BEFORE `if` in linear Wasm!
            while (self.cur.kind == .lparen) {
                const saved_lex = self.lex;
                const saved_cur = self.cur;
                _ = self.advance();
                if (self.isKw("then") or self.isKw("else")) {
                    self.lex = saved_lex;
                    self.cur = saved_cur;
                    break;
                }
                self.lex = saved_lex;
                self.cur = saved_cur;
                try self.parseFoldedExpr();
            }
            self.label_stack[self.label_depth] = lbl;
            self.label_depth += 1;
            try self.mod.instrs.append(self.alloc, .{
                .op = .@"if",
                .block_result_count = bt.count,
                .block_result0 = bt.first,
            });
            if (self.cur.kind == .lparen) {
                _ = self.advance();
                if (!self.isKw("then")) return error.UnexpectedToken;
                _ = self.advance();
                while (self.cur.kind != .rparen) {
                    if (self.cur.kind == .lparen) try self.parseFoldedExpr() else try self.parseLinearInstr();
                }
                _ = try self.expectKind(.rparen);
            }
            if (self.cur.kind == .lparen) {
                _ = self.advance();
                if (!self.isKw("else")) return error.UnexpectedToken;
                _ = self.advance();
                try self.mod.instrs.append(self.alloc, .{ .op = .@"else" });
                while (self.cur.kind != .rparen) {
                    if (self.cur.kind == .lparen) try self.parseFoldedExpr() else try self.parseLinearInstr();
                }
                _ = try self.expectKind(.rparen);
            }
            self.label_depth -= 1;
            try self.mod.instrs.append(self.alloc, .{ .op = .end });
            _ = try self.expectKind(.rparen);
            return;
        }

        // Plain folded operator: `(op imm* folded_arg*)` -> emit folded_args first, then `op imm*`!
        const instr = try self.parseInstrHeader(kw);
        while (self.cur.kind == .lparen) {
            try self.parseFoldedExpr();
        }
        try self.mod.instrs.append(self.alloc, instr);
        _ = try self.expectKind(.rparen);
    }

    fn parseLinearInstr(self: *Parser) ParseError!void {
        const tok = try self.expectKind(.keyword);
        const kw = self.text(tok);

        if (std.mem.eql(u8, kw, "block") or std.mem.eql(u8, kw, "loop") or std.mem.eql(u8, kw, "if")) {
            const op: Opcode = if (kw[0] == 'b') .block else if (kw[0] == 'l') .loop else .@"if";
            var lbl: ?[]const u8 = null;
            if (self.cur.kind == .id) lbl = self.text(self.advance());
            const bt = try self.parseBlockType();
            self.label_stack[self.label_depth] = lbl;
            self.label_depth += 1;
            try self.mod.instrs.append(self.alloc, .{
                .op = op,
                .block_result_count = bt.count,
                .block_result0 = bt.first,
            });
            return;
        }
        if (std.mem.eql(u8, kw, "else")) {
            try self.mod.instrs.append(self.alloc, .{ .op = .@"else" });
            return;
        }
        if (std.mem.eql(u8, kw, "end")) {
            if (self.cur.kind == .id) _ = self.advance();
            if (self.label_depth > 0) self.label_depth -= 1;
            try self.mod.instrs.append(self.alloc, .{ .op = .end });
            return;
        }

        const instr = try self.parseInstrHeader(kw);
        try self.mod.instrs.append(self.alloc, instr);
    }

    fn parseBlockType(self: *Parser) ParseError!struct { count: u8, first: ValType } {
        var count: u8 = 0;
        var first: ValType = .void_type;
        while (self.cur.kind == .lparen) {
            const saved_lex = self.lex;
            const saved_cur = self.cur;
            _ = self.advance();
            if (self.isKw("result")) {
                _ = self.advance();
                while (self.cur.kind == .keyword) {
                    const vt = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
                    if (count == 0) first = vt;
                    count += 1;
                }
                _ = try self.expectKind(.rparen);
            } else {
                self.lex = saved_lex;
                self.cur = saved_cur;
                break;
            }
        }
        return .{ .count = count, .first = first };
    }

    fn parseInstrHeader(self: *Parser, kw: []const u8) ParseError!LinearInstr {
        const op = opcodes.lookupOpcode(kw) orelse return error.UnknownMnemonic;
        var instr = LinearInstr{ .op = op };

        switch (op) {
            .i32_const => {
                const tok = try self.expectKind(.int_lit);
                instr.imm_i64 = try parseIntLit(self.text(tok));
                instr.imm_u32 = @truncate(@as(u64, @bitCast(instr.imm_i64)));
            },
            .i64_const => {
                const tok = try self.expectKind(.int_lit);
                instr.imm_i64 = try parseIntLit(self.text(tok));
            },
            .f32_const, .f64_const => {
                if (self.cur.kind == .float_lit or self.cur.kind == .int_lit) {
                    const tok = self.advance();
                    instr.imm_f64 = parseFloatSimple(self.text(tok));
                } else return error.UnexpectedToken;
            },
            .local_get, .local_set, .local_tee => {
                instr.imm_u32 = try self.parseLocalIndex();
            },
            .global_get, .global_set => {
                instr.imm_u32 = try self.parseIndexOrSym(&self.mod.global_syms);
            },
            .call, .ref_func => {
                instr.imm_u32 = try self.parseIndexOrSym(&self.mod.func_syms);
            },
            .br, .br_if => {
                instr.imm_u32 = try self.parseLabelIndex();
            },
            .call_indirect => {
                // Optional table idx + (type ...)
                if (self.cur.kind == .int_lit) {
                    instr.imm_u32_b = @intCast(try parseIntLit(self.text(self.advance())));
                }
                if (self.cur.kind == .lparen) {
                    _ = self.advance();
                    if (self.isKw("type")) {
                        _ = self.advance();
                        instr.imm_u32 = try self.parseIndexOrSym(&self.mod.type_syms);
                        _ = try self.expectKind(.rparen);
                    } else {
                        try self.skipBalanced();
                    }
                }
            },
            .ref_null => {
                if (self.cur.kind == .keyword) {
                    const nm = self.text(self.advance());
                    instr.imm_u32 = if (std.mem.eql(u8, nm, "func")) 0x70 else 0x6F;
                }
            },
            .i32_load, .i64_load, .i32_load8_u, .i32_store => {
                while (self.cur.kind == .keyword) {
                    const k = self.text(self.cur);
                    if (std.mem.startsWith(u8, k, "offset=")) {
                        _ = self.advance();
                        instr.imm_u32 = @intCast(try parseIntLit(k[7..]));
                    } else if (std.mem.startsWith(u8, k, "align=")) {
                        _ = self.advance();
                        instr.imm_u32_b = @intCast(try parseIntLit(k[6..]));
                    } else break;
                }
            },
            .table_get, .table_set => {
                if (self.cur.kind == .int_lit) {
                    instr.imm_u32 = @intCast(try parseIntLit(self.text(self.advance())));
                }
            },
            else => {},
        }
        return instr;
    }

    fn parseLocalIndex(self: *Parser) ParseError!u32 {
        if (self.cur.kind == .int_lit) {
            return @intCast(try parseIntLit(self.text(self.advance())));
        }
        if (self.cur.kind == .id) {
            const nm = self.text(self.advance());
            for (0..self.local_count) |i| {
                if (self.local_syms[i].name) |ln| {
                    if (std.mem.eql(u8, ln, nm)) return @intCast(i);
                }
            }
            return error.UnknownSymbol;
        }
        return error.UnexpectedToken;
    }

    fn parseLabelIndex(self: *Parser) ParseError!u32 {
        if (self.cur.kind == .int_lit) {
            return @intCast(try parseIntLit(self.text(self.advance())));
        }
        if (self.cur.kind == .id) {
            const nm = self.text(self.advance());
            var d = self.label_depth;
            while (d > 0) {
                d -= 1;
                if (self.label_stack[d]) |lbl| {
                    if (std.mem.eql(u8, lbl, nm)) return self.label_depth - 1 - d;
                }
            }
            return error.UnknownSymbol;
        }
        return error.UnexpectedToken;
    }

    fn parseIndexOrSym(self: *Parser, syms: *const std.ArrayListUnmanaged(SymbolEntry)) ParseError!u32 {
        if (self.cur.kind == .int_lit) {
            return @intCast(try parseIntLit(self.text(self.advance())));
        }
        if (self.cur.kind == .id) {
            const nm = self.text(self.advance());
            for (syms.items) |ent| {
                if (std.mem.eql(u8, ent.name, nm)) return ent.index;
            }
            return error.UnknownSymbol;
        }
        return error.UnexpectedToken;
    }

    fn parseTableDef(self: *Parser) ParseError!void {
        self.mod.table_count += 1;
        while (self.cur.kind != .rparen) {
            if (self.cur.kind == .lparen) {
                _ = self.advance();
                if (self.isKw("export")) {
                    _ = self.advance();
                    const nm = self.text(try self.expectKind(.string));
                    try self.mod.exports.append(self.alloc, .{ .name = nm, .kind = 1, .index = self.mod.table_count - 1 });
                    _ = try self.expectKind(.rparen);
                } else try self.skipBalanced();
            } else _ = self.advance();
        }
        _ = try self.expectKind(.rparen);
    }

    fn parseMemoryDef(self: *Parser) ParseError!void {
        while (self.cur.kind != .rparen) {
            if (self.cur.kind == .lparen) {
                _ = self.advance();
                if (self.isKw("export")) {
                    _ = self.advance();
                    const nm = self.text(try self.expectKind(.string));
                    try self.mod.exports.append(self.alloc, .{ .name = nm, .kind = 2, .index = 0 });
                    _ = try self.expectKind(.rparen);
                } else try self.skipBalanced();
            } else if (self.cur.kind == .int_lit) {
                if (self.mod.mem_pages_min == 0) {
                    self.mod.mem_pages_min = @intCast(try parseIntLit(self.text(self.advance())));
                } else _ = self.advance();
            } else _ = self.advance();
        }
        _ = try self.expectKind(.rparen);
    }

    fn parseGlobalDef(self: *Parser) ParseError!void {
        var g = GlobalDef{};
        if (self.cur.kind == .id) g.id = self.text(self.advance());
        const gidx: u32 = @intCast(self.mod.globals.items.len);
        if (g.id) |nm| try self.mod.global_syms.append(self.alloc, .{ .name = nm, .index = gidx });

        if (self.cur.kind == .lparen) {
            _ = self.advance();
            if (self.isKw("mut")) {
                g.mutable = true;
                _ = self.advance();
                g.val_type = opcodes.lookupValType(self.text(try self.expectKind(.keyword))) orelse return error.UnexpectedToken;
                _ = try self.expectKind(.rparen);
            } else try self.skipBalanced();
        } else if (self.cur.kind == .keyword) {
            g.val_type = opcodes.lookupValType(self.text(self.advance())) orelse return error.UnexpectedToken;
        }

        if (self.cur.kind == .lparen) {
            _ = self.advance();
            if (self.isKw("i32.const") or self.isKw("i64.const")) {
                _ = self.advance();
                g.init_i64 = try parseIntLit(self.text(try self.expectKind(.int_lit)));
            }
            _ = try self.expectKind(.rparen);
        }
        _ = try self.expectKind(.rparen);
        try self.mod.globals.append(self.alloc, g);
    }

    fn parseModuleExport(self: *Parser) ParseError!void {
        const nm = self.text(try self.expectKind(.string));
        _ = try self.expectKind(.lparen);
        const kind_kw = self.text(try self.expectKind(.keyword));
        var kind: u8 = 0;
        var idx: u32 = 0;
        if (std.mem.eql(u8, kind_kw, "func")) {
            kind = 0;
            idx = try self.parseIndexOrSym(&self.mod.func_syms);
        } else if (std.mem.eql(u8, kind_kw, "memory")) {
            kind = 2;
            if (self.cur.kind == .int_lit) idx = @intCast(try parseIntLit(self.text(self.advance())));
        } else if (std.mem.eql(u8, kind_kw, "table")) {
            kind = 1;
            if (self.cur.kind == .int_lit) idx = @intCast(try parseIntLit(self.text(self.advance())));
        } else if (std.mem.eql(u8, kind_kw, "global")) {
            kind = 3;
            idx = try self.parseIndexOrSym(&self.mod.global_syms);
        }
        _ = try self.expectKind(.rparen);
        _ = try self.expectKind(.rparen);
        try self.mod.exports.append(self.alloc, .{ .name = nm, .kind = kind, .index = idx });
    }

    fn parseElemSeg(self: *Parser) ParseError!void {
        var seg = ElemSeg{};
        if (self.cur.kind == .lparen) {
            _ = self.advance();
            if (self.isKw("i32.const")) {
                _ = self.advance();
                seg.offset = @intCast(try parseIntLit(self.text(try self.expectKind(.int_lit))));
            }
            _ = try self.expectKind(.rparen);
        }
        if (self.isKw("func")) _ = self.advance();
        while (self.cur.kind == .id or self.cur.kind == .int_lit) {
            const fidx = try self.parseIndexOrSym(&self.mod.func_syms);
            if (seg.func_count < 32) {
                seg.func_indices[seg.func_count] = fidx;
                seg.func_count += 1;
            }
        }
        _ = try self.expectKind(.rparen);
        try self.mod.elem_segs.append(self.alloc, seg);
    }

    fn parseDataSeg(self: *Parser) ParseError!void {
        var seg = DataSeg{};
        if (self.cur.kind == .lparen) {
            _ = self.advance();
            if (self.isKw("i32.const")) {
                _ = self.advance();
                seg.offset = @intCast(try parseIntLit(self.text(try self.expectKind(.int_lit))));
            }
            _ = try self.expectKind(.rparen);
        }
        var h: u64 = 0xcbf29ce484222325;
        while (self.cur.kind == .string) {
            const raw = self.text(self.advance());
            var i: usize = 0;
            while (i < raw.len) {
                var b: u8 = raw[i];
                if (b == '\\' and i + 1 < raw.len) {
                    const nxt = raw[i + 1];
                    if (nxt == 'n') {
                        b = '\n';
                        i += 2;
                    } else if (nxt == 't') {
                        b = '\t';
                        i += 2;
                    } else if (nxt == '"' or nxt == '\\') {
                        b = nxt;
                        i += 2;
                    } else if (i + 2 < raw.len and isHex(nxt) and isHex(raw[i + 2])) {
                        b = (hexVal(nxt) << 4) | hexVal(raw[i + 2]);
                        i += 3;
                    } else {
                        i += 2;
                    }
                } else {
                    i += 1;
                }
                h ^= b;
                h *%= 0x100000001b3;
                seg.decoded_len += 1;
            }
        }
        seg.hash = h;
        _ = try self.expectKind(.rparen);
        try self.mod.data_segs.append(self.alloc, seg);
    }
};

fn isHex(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
}

fn hexVal(c: u8) u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    return c - 'A' + 10;
}

fn parseIntLit(s: []const u8) ParseError!i64 {
    if (s.len == 0) return error.InvalidNumber;
    var i: usize = 0;
    var neg = false;
    if (s[0] == '-') {
        neg = true;
        i = 1;
    } else if (s[0] == '+') {
        i = 1;
    }
    var base: u64 = 10;
    if (i + 1 < s.len and s[i] == '0' and (s[i + 1] == 'x' or s[i + 1] == 'X')) {
        base = 16;
        i += 2;
    }
    var acc: u64 = 0;
    var digits: usize = 0;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (c == '_') continue;
        const d: u64 = if (c >= '0' and c <= '9')
            c - '0'
        else if (base == 16 and c >= 'a' and c <= 'f')
            c - 'a' + 10
        else if (base == 16 and c >= 'A' and c <= 'F')
            c - 'A' + 10
        else
            return error.InvalidNumber;
        if (d >= base) return error.InvalidNumber;
        acc = acc *% base +% d;
        digits += 1;
    }
    if (digits == 0) return error.InvalidNumber;
    if (neg) return -%@as(i64, @bitCast(acc));
    return @bitCast(acc);
}

fn parseFloatSimple(s: []const u8) f64 {
    if (std.mem.indexOf(u8, s, "nan") != null) return std.math.nan(f64);
    if (std.mem.indexOf(u8, s, "inf") != null) {
        return if (s[0] == '-') -std.math.inf(f64) else std.math.inf(f64);
    }
    return std.fmt.parseFloat(f64, s) catch 0.0;
}
