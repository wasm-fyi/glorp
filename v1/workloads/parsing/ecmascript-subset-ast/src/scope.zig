const std = @import("std");
const ast_mod = @import("ast.zig");
const AstPool = ast_mod.AstPool;
const AstNode = ast_mod.AstNode;
const NodeKind = ast_mod.NodeKind;
const VarKind = ast_mod.VarKind;
const NONE = ast_mod.NONE;

pub const ScopeKind = enum(u8) {
    global = 0,
    function,
    block,
    for_loop,
    catch_scope,
    class_scope,
};

pub const BindingKind = enum(u8) {
    v_var = 0,
    v_let,
    v_const,
    v_func,
    v_class,
    v_param,
    v_catch,
};

pub const Binding = struct {
    name_hash: u32 = 0,
    tok_start: u32 = 0,
    tok_len: u16 = 0,
    scope_idx: u16 = 0,
    kind: BindingKind = .v_var,
    initialized: bool = false,
    captured: bool = false,
    referenced: bool = false,
};

pub const ScopeFrame = struct {
    kind: ScopeKind = .global,
    parent: u16 = 0xFFFF,
    func_depth: u16 = 0,
    binding_start: u16 = 0,
};

pub const ScopeStats = struct {
    scopes_created: u32 = 0,
    bindings_declared: u32 = 0,
    hoisted_vars: u32 = 0,
    hoisted_funcs: u32 = 0,
    hoist_conflicts: u32 = 0,
    tdz_violations: u32 = 0,
    const_reassignments: u32 = 0,
    closure_captures: u32 = 0,
    shadow_count: u32 = 0,
    global_refs: u32 = 0,
};

const MAX_BINDINGS: usize = 1024;
const MAX_SCOPES: usize = 128;

/// Two-pass ECMAScript Lexical Scope Stack & Hoist Checker:
///  - Pass 1 (Instantiation): Hoists `var` and `function` declarations to the enclosing
///    function/global variable scope while detecting illegal var-vs-let/const hoist conflicts,
///    and registers block-scoped `let`/`const`/`class` bindings in TDZ (uninitialized).
///  - Pass 2 (Resolution): Marks bindings initialized at declaration points, checks TDZ
///    references, detects `const` reassignments, marks closure captures across function
///    boundaries, and tracks shadowing and unresolved global references.
pub const ScopeAnalyzer = struct {
    src: []const u8,
    ast: *const AstPool,
    bindings: [MAX_BINDINGS]Binding = @splat(Binding{}),
    binding_len: usize = 0,
    scopes: [MAX_SCOPES]ScopeFrame = @splat(ScopeFrame{}),
    scope_depth: usize = 0,
    stats: ScopeStats = .{},

    pub fn init(src: []const u8, ast: *const AstPool) ScopeAnalyzer {
        return .{ .src = src, .ast = ast };
    }

    pub fn reset(self: *ScopeAnalyzer, src: []const u8, ast: *const AstPool) void {
        self.src = src;
        self.ast = ast;
        self.binding_len = 0;
        self.scope_depth = 0;
        self.stats = .{};
    }

    inline fn nameEq(self: *const ScopeAnalyzer, a_hash: u32, a_start: u32, a_len: u16, b: Binding) bool {
        if (a_hash != b.name_hash or a_len != b.tok_len) return false;
        const as: usize = a_start;
        const bs: usize = b.tok_start;
        return std.mem.eql(u8, self.src[as .. as + a_len], self.src[bs .. bs + b.tok_len]);
    }

    fn currentVarScopeIdx(self: *const ScopeAnalyzer) usize {
        var i = self.scope_depth;
        while (i > 0) {
            i -= 1;
            const k = self.scopes[i].kind;
            if (k == .global or k == .function) return i;
        }
        return 0;
    }

    fn currentFuncDepth(self: *const ScopeAnalyzer) u16 {
        if (self.scope_depth == 0) return 0;
        return self.scopes[self.scope_depth - 1].func_depth;
    }

    fn pushScope(self: *ScopeAnalyzer, kind: ScopeKind) void {
        if (self.scope_depth >= MAX_SCOPES) return;
        const parent_fd: u16 = if (self.scope_depth == 0) 0 else self.scopes[self.scope_depth - 1].func_depth;
        const fd: u16 = if (kind == .function) parent_fd + 1 else parent_fd;
        self.scopes[self.scope_depth] = .{
            .kind = kind,
            .parent = if (self.scope_depth == 0) 0xFFFF else @intCast(self.scope_depth - 1),
            .func_depth = fd,
            .binding_start = @intCast(self.binding_len),
        };
        self.scope_depth += 1;
        self.stats.scopes_created += 1;
    }

    fn popScope(self: *ScopeAnalyzer) void {
        if (self.scope_depth == 0) return;
        self.scope_depth -= 1;
        self.binding_len = self.scopes[self.scope_depth].binding_start;
    }

    fn findInScope(self: *const ScopeAnalyzer, scope_idx: usize, h: u32, start: u32, len: u16) ?usize {
        var i = self.binding_len;
        while (i > 0) {
            i -= 1;
            if (self.bindings[i].scope_idx == scope_idx and self.nameEq(h, start, len, self.bindings[i])) {
                return i;
            }
        }
        return null;
    }

    fn findVisible(self: *const ScopeAnalyzer, h: u32, start: u32, len: u16) ?usize {
        var i = self.binding_len;
        while (i > 0) {
            i -= 1;
            if (self.nameEq(h, start, len, self.bindings[i])) {
                return i;
            }
        }
        return null;
    }

    fn declareBinding(self: *ScopeAnalyzer, h: u32, start: u32, len: u16, kind: BindingKind, initialized: bool) void {
        if (len == 0 or self.scope_depth == 0) return;
        const cur_scope = self.scope_depth - 1;
        const target_scope = if (kind == .v_var) self.currentVarScopeIdx() else cur_scope;

        // Hoist conflict check (ECMA-262 §14.2.1):
        // If hoisting a `var` out of inner lexical scopes up to `target_scope`,
        // check EVERY intervening lexical scope AND `target_scope` for a conflicting `let`/`const`/`class`!
        if (kind == .v_var) {
            self.stats.hoisted_vars += 1;
            var s: usize = cur_scope;
            while (true) {
                if (self.findInScope(s, h, start, len)) |existing_idx| {
                    const ek = self.bindings[existing_idx].kind;
                    if (ek == .v_let or ek == .v_const or ek == .v_class) {
                        self.stats.hoist_conflicts += 1;
                        return;
                    }
                    if (s == target_scope and ek == .v_var) {
                        // Duplicate `var` in same variable scope is legal in JS
                        return;
                    }
                }
                if (s == target_scope or s == 0) break;
                s -= 1;
            }
        } else {
            if (kind == .v_func) self.stats.hoisted_funcs += 1;
            // Lexical binding in current scope: check for redeclaration conflict in same scope
            if (self.findInScope(cur_scope, h, start, len)) |existing_idx| {
                const ek = self.bindings[existing_idx].kind;
                if (kind == .v_let or kind == .v_const or kind == .v_class or ek == .v_let or ek == .v_const or ek == .v_class) {
                    self.stats.hoist_conflicts += 1;
                    return;
                }
                return;
            }
            // Check shadowing of an outer scope binding
            if (self.findVisible(h, start, len) != null) {
                self.stats.shadow_count += 1;
            }
        }

        if (self.binding_len >= MAX_BINDINGS) return;
        self.bindings[self.binding_len] = .{
            .name_hash = h,
            .tok_start = start,
            .tok_len = len,
            .scope_idx = @intCast(target_scope),
            .kind = kind,
            .initialized = initialized,
        };
        self.binding_len += 1;
        self.stats.bindings_declared += 1;
    }

    fn markInitialized(self: *ScopeAnalyzer, pat_id: u32) void {
        if (pat_id == NONE or pat_id >= self.ast.node_len) return;
        const n = self.ast.nodes[pat_id];
        switch (n.kind) {
            .ident_pat => {
                if (self.scope_depth == 0) return;
                if (self.findInScope(self.scope_depth - 1, n.name_hash, n.tok_start, n.tok_len)) |idx| {
                    self.bindings[idx].initialized = true;
                }
            },
            .assign_pat, .rest_elem => self.markInitialized(n.a),
            .prop_pat => self.markInitialized(n.b),
            .array_pat, .object_pat => {
                for (self.ast.childSlice(n)) |ch| self.markInitialized(ch);
            },
            else => {},
        }
    }

    fn declarePattern(self: *ScopeAnalyzer, pat_id: u32, kind: BindingKind, initialized: bool) void {
        if (pat_id == NONE or pat_id >= self.ast.node_len) return;
        const n = self.ast.nodes[pat_id];
        switch (n.kind) {
            .ident_pat => self.declareBinding(n.name_hash, n.tok_start, n.tok_len, kind, initialized),
            .assign_pat, .rest_elem => self.declarePattern(n.a, kind, initialized),
            .prop_pat => self.declarePattern(n.b, kind, initialized),
            .array_pat, .object_pat => {
                for (self.ast.childSlice(n)) |ch| self.declarePattern(ch, kind, initialized);
            },
            else => {},
        }
    }

    /// Pass 1: Hoist `var` declarations through blocks/loops/if/try (stopping at function boundaries)
    fn hoistVarsInNode(self: *ScopeAnalyzer, id: u32) void {
        if (id == NONE or id >= self.ast.node_len) return;
        const n = self.ast.nodes[id];
        switch (n.kind) {
            .var_decl => {
                if (@as(VarKind, @enumFromInt(n.op)) == .v_var) {
                    for (self.ast.childSlice(n)) |decl_id| {
                        const dn = self.ast.nodes[decl_id];
                        self.declarePattern(dn.a, .v_var, true);
                    }
                }
            },
            .block_stmt, .program, .switch_stmt, .switch_case => {
                for (self.ast.childSlice(n)) |ch| self.hoistVarsInNode(ch);
            },
            .if_stmt => {
                self.hoistVarsInNode(n.b);
                self.hoistVarsInNode(n.c);
            },
            .while_stmt, .do_while_stmt => self.hoistVarsInNode(n.a),
            .for_stmt => {
                self.hoistVarsInNode(n.a);
                self.hoistVarsInNode(n.d);
            },
            .for_in_stmt, .for_of_stmt => {
                self.hoistVarsInNode(n.a);
                self.hoistVarsInNode(n.c);
            },
            .try_stmt => {
                self.hoistVarsInNode(n.a);
                if (n.b != NONE) self.hoistVarsInNode(self.ast.nodes[n.b].b);
                self.hoistVarsInNode(n.c);
            },
            .labeled_stmt, .export_decl => self.hoistVarsInNode(n.a),
            else => {},
        }
    }

    /// Pass 1 for direct lexical declarations (`let`, `const`, `class`, `function`) in a statement list
    fn hoistLexicalsInList(self: *ScopeAnalyzer, stmts: []const u32, hoist_vars: bool) void {
        // First register lexical bindings in current scope
        for (stmts) |sid| {
            if (sid == NONE or sid >= self.ast.node_len) continue;
            var n = self.ast.nodes[sid];
            if (n.kind == .export_decl and n.a != NONE) {
                n = self.ast.nodes[n.a];
            }
            switch (n.kind) {
                .var_decl => {
                    const vk: VarKind = @enumFromInt(n.op);
                    if (vk == .v_let or vk == .v_const) {
                        const bk: BindingKind = if (vk == .v_let) .v_let else .v_const;
                        for (self.ast.childSlice(n)) |decl_id| {
                            const dn = self.ast.nodes[decl_id];
                            self.declarePattern(dn.a, bk, false); // TDZ until initializer runs!
                        }
                    }
                },
                .func_decl => {
                    self.declareBinding(n.name_hash, n.tok_start, n.tok_len, .v_func, true);
                },
                .class_decl => {
                    self.declareBinding(n.name_hash, n.tok_start, n.tok_len, .v_class, false);
                },
                else => {},
            }
        }
        // Then hoist `var` declarations inside nested blocks so `var` vs `let` conflicts are caught!
        if (hoist_vars) {
            for (stmts) |sid| {
                self.hoistVarsInNode(sid);
            }
        }
    }

    fn resolveIdent(self: *ScopeAnalyzer, n: AstNode, is_write: bool) void {
        if (n.tok_len == 0) return;
        if (self.findVisible(n.name_hash, n.tok_start, n.tok_len)) |idx| {
            var b = &self.bindings[idx];
            b.referenced = true;
            // TDZ check: uninitialized `let` / `const` / `class` referenced before declaration!
            if (!b.initialized and (b.kind == .v_let or b.kind == .v_const or b.kind == .v_class)) {
                self.stats.tdz_violations += 1;
            }
            if (is_write and b.kind == .v_const) {
                self.stats.const_reassignments += 1;
            }
            // Closure capture check: declared in an outer non-global function scope!
            const decl_scope = self.scopes[b.scope_idx];
            if (decl_scope.kind != .global and decl_scope.func_depth < self.currentFuncDepth()) {
                if (!b.captured) {
                    b.captured = true;
                    self.stats.closure_captures += 1;
                }
            }
        } else {
            self.stats.global_refs += 1;
        }
    }

    pub fn analyzeProgram(self: *ScopeAnalyzer, prog_id: u32) void {
        if (prog_id == NONE or prog_id >= self.ast.node_len) return;
        const prog = self.ast.nodes[prog_id];
        const stmts = self.ast.childSlice(prog);

        self.pushScope(.global);
        self.hoistLexicalsInList(stmts, true);
        for (stmts) |sid| {
            self.visitNode(sid);
        }
        self.popScope();
    }

    fn visitPatternDefaults(self: *ScopeAnalyzer, pat_id: u32) void {
        if (pat_id == NONE or pat_id >= self.ast.node_len) return;
        const n = self.ast.nodes[pat_id];
        switch (n.kind) {
            .assign_pat => {
                self.visitNode(n.b); // default expression
                self.visitPatternDefaults(n.a);
            },
            .rest_elem => self.visitPatternDefaults(n.a),
            .prop_pat => {
                if (n.a != NONE) self.visitNode(n.a); // computed key
                self.visitPatternDefaults(n.b);
            },
            .array_pat, .object_pat => {
                for (self.ast.childSlice(n)) |ch| self.visitPatternDefaults(ch);
            },
            else => {},
        }
    }

    fn visitFunctionLike(self: *ScopeAnalyzer, node: AstNode, body_id: u32, register_self_name: bool) void {
        self.pushScope(.function);
        if (register_self_name and node.tok_len > 0) {
            self.declareBinding(node.name_hash, node.tok_start, node.tok_len, .v_func, true);
        }
        // Declare formal parameters (check defaults before marking initialized)
        for (self.ast.childSlice(node)) |pid| {
            self.declarePattern(pid, .v_param, false);
            self.visitPatternDefaults(pid);
            self.markInitialized(pid);
        }
        if (body_id != NONE and body_id < self.ast.node_len) {
            const body = self.ast.nodes[body_id];
            if (body.kind == .block_stmt) {
                const stmts = self.ast.childSlice(body);
                self.hoistLexicalsInList(stmts, true);
                for (stmts) |sid| self.visitNode(sid);
            } else {
                // Arrow expression body
                self.visitNode(body_id);
            }
        }
        self.popScope();
    }

    fn visitNode(self: *ScopeAnalyzer, id: u32) void {
        if (id == NONE or id >= self.ast.node_len) return;
        const n = self.ast.nodes[id];
        switch (n.kind) {
            .block_stmt => {
                const stmts = self.ast.childSlice(n);
                self.pushScope(.block);
                // Lexical declarations in block (plus check nested vars against this block's let/const!)
                self.hoistLexicalsInList(stmts, false);
                for (stmts) |sid| self.visitNode(sid);
                self.popScope();
            },
            .var_decl => {
                const vk: VarKind = @enumFromInt(n.op);
                for (self.ast.childSlice(n)) |decl_id| {
                    const dn = self.ast.nodes[decl_id];
                    // If `var` inside a nested block, check hoist conflict against enclosing lexical scopes
                    if (vk == .v_var) {
                        self.declarePattern(dn.a, .v_var, true);
                    }
                    if (dn.b != NONE) self.visitNode(dn.b);
                    self.visitPatternDefaults(dn.a);
                    self.markInitialized(dn.a);
                }
            },
            .func_decl => self.visitFunctionLike(n, n.a, false),
            .func_expr => self.visitFunctionLike(n, n.a, true),
            .arrow_func => self.visitFunctionLike(n, n.a, false),
            .class_decl, .class_expr => {
                if (n.a != NONE) self.visitNode(n.a); // extends expr evaluated before class initialized
                if (n.kind == .class_decl and self.scope_depth > 0) {
                    if (self.findInScope(self.scope_depth - 1, n.name_hash, n.tok_start, n.tok_len)) |idx| {
                        self.bindings[idx].initialized = true;
                    }
                }
                self.pushScope(.class_scope);
                if (n.kind == .class_expr and n.tok_len > 0) {
                    self.declareBinding(n.name_hash, n.tok_start, n.tok_len, .v_class, true);
                }
                for (self.ast.childSlice(n)) |mid| self.visitNode(mid);
                self.popScope();
            },
            .class_method => {
                if (n.a != NONE) self.visitNode(n.a); // computed key
                self.visitFunctionLike(n, n.b, false);
            },
            .class_field => {
                if (n.a != NONE) self.visitNode(n.a);
                if (n.b != NONE) self.visitNode(n.b);
            },
            .if_stmt => {
                self.visitNode(n.a);
                self.visitNode(n.b);
                self.visitNode(n.c);
            },
            .for_stmt => {
                self.pushScope(.for_loop);
                if (n.a != NONE) {
                    const init_n = self.ast.nodes[n.a];
                    if (init_n.kind == .var_decl) {
                        const vk: VarKind = @enumFromInt(init_n.op);
                        if (vk == .v_let or vk == .v_const) {
                            const bk: BindingKind = if (vk == .v_let) .v_let else .v_const;
                            for (self.ast.childSlice(init_n)) |d| {
                                self.declarePattern(self.ast.nodes[d].a, bk, false);
                            }
                        }
                    }
                    self.visitNode(n.a);
                }
                self.visitNode(n.b);
                self.visitNode(n.c);
                self.visitNode(n.d);
                self.popScope();
            },
            .for_in_stmt, .for_of_stmt => {
                self.pushScope(.for_loop);
                self.visitNode(n.b); // iterable evaluated before loop binding initialized
                if (n.a != NONE) {
                    const lhs = self.ast.nodes[n.a];
                    if (lhs.kind == .var_decl) {
                        const vk: VarKind = @enumFromInt(lhs.op);
                        const bk: BindingKind = switch (vk) {
                            .v_var => .v_var,
                            .v_let => .v_let,
                            .v_const => .v_const,
                        };
                        for (self.ast.childSlice(lhs)) |d| {
                            const dn = self.ast.nodes[d];
                            self.declarePattern(dn.a, bk, true);
                            self.visitPatternDefaults(dn.a);
                        }
                    } else {
                        self.visitNode(n.a);
                    }
                }
                self.visitNode(n.c);
                self.popScope();
            },
            .while_stmt => {
                self.visitNode(n.a);
                self.visitNode(n.b);
            },
            .do_while_stmt => {
                self.visitNode(n.a);
                self.visitNode(n.b);
            },
            .switch_stmt => {
                self.visitNode(n.a);
                self.pushScope(.block);
                for (self.ast.childSlice(n)) |cid| {
                    const cn = self.ast.nodes[cid];
                    self.visitNode(cn.a);
                    for (self.ast.childSlice(cn)) |s| self.visitNode(s);
                }
                self.popScope();
            },
            .try_stmt => {
                self.visitNode(n.a);
                if (n.b != NONE) {
                    const cn = self.ast.nodes[n.b];
                    self.pushScope(.catch_scope);
                    if (cn.a != NONE) {
                        self.declarePattern(cn.a, .v_catch, true);
                        self.visitPatternDefaults(cn.a);
                    }
                    self.visitNode(cn.b);
                    self.popScope();
                }
                self.visitNode(n.c);
            },
            .expr_stmt, .return_stmt, .throw_stmt, .labeled_stmt, .export_decl, .unary_expr, .spread_elem => {
                self.visitNode(n.a);
            },
            .update_expr => {
                if (n.a != NONE and self.ast.nodes[n.a].kind == .ident_expr) {
                    self.resolveIdent(self.ast.nodes[n.a], true);
                } else {
                    self.visitNode(n.a);
                }
            },
            .assign_expr => {
                self.visitNode(n.b);
                if (n.a != NONE and self.ast.nodes[n.a].kind == .ident_expr) {
                    self.resolveIdent(self.ast.nodes[n.a], true);
                } else {
                    self.visitNode(n.a);
                }
            },
            .binary_expr, .logical_expr => {
                self.visitNode(n.a);
                self.visitNode(n.b);
            },
            .cond_expr => {
                self.visitNode(n.a);
                self.visitNode(n.b);
                self.visitNode(n.c);
            },
            .member_expr => {
                self.visitNode(n.a);
                if (n.b != NONE) self.visitNode(n.b); // computed property
            },
            .call_expr, .new_expr => {
                self.visitNode(n.a);
                for (self.ast.childSlice(n)) |arg| self.visitNode(arg);
            },
            .array_lit, .object_lit, .seq_expr, .template_lit => {
                for (self.ast.childSlice(n)) |ch| self.visitNode(ch);
            },
            .object_prop => {
                if (n.a != NONE) self.visitNode(n.a);
                self.visitNode(n.b);
            },
            .ident_expr => self.resolveIdent(n, false),
            else => {},
        }
    }
};
