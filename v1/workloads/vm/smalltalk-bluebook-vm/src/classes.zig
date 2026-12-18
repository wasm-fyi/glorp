const oop = @import("oop.zig");
const Oop = oop.Oop;
const ObjectMemory = oop.ObjectMemory;

// Class object layout: [0]=superclass, [1]=methodDict, [2]=instSize(intOop), [3]=nameSymbol
pub const CLS_SUPERCLASS: usize = 0;
pub const CLS_METHOD_DICT: usize = 1;
pub const CLS_INST_SIZE: usize = 2;
pub const CLS_NAME: usize = 3;
pub const CLS_FIELDS: u16 = 4;

// MethodDictionary layout: [0]=keysArray, [1]=valsArray, [2]=count(intOop)
pub const MD_KEYS: usize = 0;
pub const MD_VALS: usize = 1;
pub const MD_COUNT: usize = 2;
pub const MD_FIELDS: u16 = 3;
pub const MD_CAP: u16 = 32;

// CompiledMethod layout: [0]=header(intOop: numArgs | numTemps<<6 | prim<<12), [1]=literalsArray, [2]=bytecodesByteArray
pub const CM_HEADER: usize = 0;
pub const CM_LITERALS: usize = 1;
pub const CM_BYTES: usize = 2;
pub const CM_FIELDS: u16 = 3;

// MethodContext layout: [0]=sender, [1]=pc(int), [2]=stackp(int), [3]=method, [4]=receiver, [5..]=temps+stack
pub const CTX_SENDER: usize = 0;
pub const CTX_PC: usize = 1;
pub const CTX_STACKP: usize = 2;
pub const CTX_METHOD: usize = 3;
pub const CTX_RECEIVER: usize = 4;
pub const CTX_BASE: usize = 5;
pub const CTX_TOTAL_WORDS: u16 = 29; // 5 header + 24 temps/stack

// BlockContext layout: [0]=sender, [1]=pc(int), [2]=stackp(int), [3]=nargs(int), [4]=initialIP(int), [5]=homeCtx, [6..]=temps+stack
pub const BLK_SENDER: usize = 0;
pub const BLK_PC: usize = 1;
pub const BLK_STACKP: usize = 2;
pub const BLK_NARGS: usize = 3;
pub const BLK_INITIAL_IP: usize = 4;
pub const BLK_HOME: usize = 5;
pub const BLK_BASE: usize = 6;
pub const BLK_TOTAL_WORDS: u16 = 30;

// Primitives
pub const PRIM_NONE: u16 = 0;
pub const PRIM_ADD: u16 = 1;
pub const PRIM_SUB: u16 = 2;
pub const PRIM_LT: u16 = 3;
pub const PRIM_GT: u16 = 4;
pub const PRIM_LE: u16 = 5;
pub const PRIM_GE: u16 = 6;
pub const PRIM_EQ: u16 = 7;
pub const PRIM_NE: u16 = 8;
pub const PRIM_MUL: u16 = 9;
pub const PRIM_DIV: u16 = 10;
pub const PRIM_MOD: u16 = 11;
pub const PRIM_QUO: u16 = 12;
pub const PRIM_BIT_AND: u16 = 14;
pub const PRIM_BIT_OR: u16 = 15;
pub const PRIM_BIT_SHIFT: u16 = 17;
pub const PRIM_MAKE_POINT: u16 = 18;
pub const PRIM_AT: u16 = 60;
pub const PRIM_AT_PUT: u16 = 61;
pub const PRIM_SIZE: u16 = 62;
pub const PRIM_NEW: u16 = 70;
pub const PRIM_NEW_SIZE: u16 = 71;
pub const PRIM_BLOCK_COPY: u16 = 80;
pub const PRIM_VALUE: u16 = 81;
pub const PRIM_VALUE_ARG: u16 = 82;
pub const PRIM_IDENT_EQ: u16 = 110;
pub const PRIM_CLASS: u16 = 111;

pub const Image = struct {
    mem: *ObjectMemory,

    // Core classes
    cls_object: Oop = oop.NIL_OOP,
    cls_behavior: Oop = oop.NIL_OOP,
    cls_magnitude: Oop = oop.NIL_OOP,
    cls_number: Oop = oop.NIL_OOP,
    cls_small_int: Oop = oop.NIL_OOP,
    cls_boolean: Oop = oop.NIL_OOP,
    cls_true: Oop = oop.NIL_OOP,
    cls_false: Oop = oop.NIL_OOP,
    cls_undefined: Oop = oop.NIL_OOP,
    cls_collection: Oop = oop.NIL_OOP,
    cls_seq_collection: Oop = oop.NIL_OOP,
    cls_array: Oop = oop.NIL_OOP,
    cls_byte_array: Oop = oop.NIL_OOP,
    cls_symbol: Oop = oop.NIL_OOP,
    cls_method_dict: Oop = oop.NIL_OOP,
    cls_compiled_method: Oop = oop.NIL_OOP,
    cls_method_ctx: Oop = oop.NIL_OOP,
    cls_block_ctx: Oop = oop.NIL_OOP,
    cls_point: Oop = oop.NIL_OOP,
    cls_rectangle: Oop = oop.NIL_OOP,
    cls_proxy: Oop = oop.NIL_OOP,
    cls_message: Oop = oop.NIL_OOP,

    // 32 special selectors (Bluebook bytecodes 176..207)
    special_selectors: [32]Oop = undefined,
    special_arg_counts: [32]u8 = undefined,

    // Interned symbols table
    symbols: [128]Oop = undefined,
    sym_count: usize = 0,
    sym_dnu: Oop = oop.NIL_OOP,

    pub fn intern(self: *Image, name: []const u8) !Oop {
        for (0..self.sym_count) |i| {
            if (self.mem.bytesEqual(self.symbols[i], name)) {
                return self.symbols[i];
            }
        }
        const s = try self.mem.allocBytes(self.cls_symbol, name, true);
        if (self.sym_count < 128) {
            self.symbols[self.sym_count] = s;
            self.sym_count += 1;
        }
        return s;
    }

    pub fn makeClass(self: *Image, name: []const u8, super_cls: Oop, inst_size: i32) !Oop {
        const cls = try self.mem.allocWords(self.cls_behavior, CLS_FIELDS, true);
        const md = try self.mem.allocWords(self.cls_method_dict, MD_FIELDS, true);
        const keys = try self.mem.allocWords(self.cls_array, MD_CAP, true);
        const vals = try self.mem.allocWords(self.cls_array, MD_CAP, true);
        self.mem.storePointer(md, MD_KEYS, keys);
        self.mem.storePointer(md, MD_VALS, vals);
        self.mem.storePointer(md, MD_COUNT, oop.intOop(0));

        self.mem.storePointer(cls, CLS_SUPERCLASS, super_cls);
        self.mem.storePointer(cls, CLS_METHOD_DICT, md);
        self.mem.storePointer(cls, CLS_INST_SIZE, oop.intOop(inst_size));
        self.mem.storePointer(cls, CLS_NAME, try self.intern(name));
        return cls;
    }

    pub fn installMethod(self: *Image, cls: Oop, selector: Oop, method: Oop) void {
        const md = self.mem.fetchPointer(cls, CLS_METHOD_DICT);
        const keys = self.mem.fetchPointer(md, MD_KEYS);
        const vals = self.mem.fetchPointer(md, MD_VALS);
        const count: usize = @intCast(oop.oopInt(self.mem.fetchPointer(md, MD_COUNT)));

        for (0..count) |i| {
            if (self.mem.fetchPointer(keys, i) == selector) {
                self.mem.storePointer(vals, i, method);
                return;
            }
        }
        if (count < MD_CAP) {
            self.mem.storePointer(keys, count, selector);
            self.mem.storePointer(vals, count, method);
            self.mem.storePointer(md, MD_COUNT, oop.intOop(@intCast(count + 1)));
        }
    }

    pub fn installPrim(self: *Image, cls: Oop, sel_name: []const u8, num_args: u16, prim: u16) !void {
        const sel = try self.intern(sel_name);
        const lits = try self.mem.allocWords(self.cls_array, 0, true);
        const bc = try self.mem.allocBytes(self.cls_byte_array, &[_]u8{120}, true); // return self
        const m = try self.mem.allocWords(self.cls_compiled_method, CM_FIELDS, true);
        const hdr: i32 = @as(i32, num_args) | (@as(i32, prim) << 12);
        self.mem.storePointer(m, CM_HEADER, oop.intOop(hdr));
        self.mem.storePointer(m, CM_LITERALS, lits);
        self.mem.storePointer(m, CM_BYTES, bc);
        self.installMethod(cls, sel, m);
    }

    pub fn bootstrap(self: *Image, mem: *ObjectMemory) !void {
        self.mem = mem;
        self.sym_count = 0;

        // Allocate nil, false, true at fixed oops 0, 2, 4
        _ = try mem.allocFixedAt(0, oop.NIL_OOP, 0);
        _ = try mem.allocFixedAt(1, oop.NIL_OOP, 0);
        _ = try mem.allocFixedAt(2, oop.NIL_OOP, 0);

        // Pre-allocate meta classes (Object, Behavior, Array, Symbol, ByteArray, MethodDictionary, CompiledMethod)
        self.cls_object = try mem.allocWords(oop.NIL_OOP, CLS_FIELDS, true);
        self.cls_behavior = try mem.allocWords(oop.NIL_OOP, CLS_FIELDS, true);
        self.cls_array = try mem.allocWords(self.cls_behavior, CLS_FIELDS, true);
        self.cls_byte_array = try mem.allocWords(self.cls_behavior, CLS_FIELDS, true);
        self.cls_symbol = try mem.allocWords(self.cls_behavior, CLS_FIELDS, true);
        self.cls_method_dict = try mem.allocWords(self.cls_behavior, CLS_FIELDS, true);
        self.cls_compiled_method = try mem.allocWords(self.cls_behavior, CLS_FIELDS, true);

        // Helper to initialize pre-allocated core classes' method dicts
        const initCore = struct {
            fn f(img: *Image, c: Oop, sup: Oop, nm: []const u8, sz: i32) !void {
                img.mem.setClass(c, img.cls_behavior);
                const md = try img.mem.allocWords(img.cls_method_dict, MD_FIELDS, true);
                const ks = try img.mem.allocWords(img.cls_array, MD_CAP, true);
                const vs = try img.mem.allocWords(img.cls_array, MD_CAP, true);
                img.mem.storePointer(md, MD_KEYS, ks);
                img.mem.storePointer(md, MD_VALS, vs);
                img.mem.storePointer(md, MD_COUNT, oop.intOop(0));
                img.mem.storePointer(c, CLS_SUPERCLASS, sup);
                img.mem.storePointer(c, CLS_METHOD_DICT, md);
                img.mem.storePointer(c, CLS_INST_SIZE, oop.intOop(sz));
                img.mem.storePointer(c, CLS_NAME, try img.intern(nm));
            }
        }.f;

        try initCore(self, self.cls_object, oop.NIL_OOP, "Object", 0);
        try initCore(self, self.cls_behavior, self.cls_object, "Behavior", 4);
        self.cls_collection = try self.makeClass("Collection", self.cls_object, 0);
        self.cls_seq_collection = try self.makeClass("SequenceableCollection", self.cls_collection, 0);
        try initCore(self, self.cls_array, self.cls_seq_collection, "Array", 0);
        try initCore(self, self.cls_byte_array, self.cls_seq_collection, "ByteArray", 0);
        try initCore(self, self.cls_symbol, self.cls_byte_array, "Symbol", 0);
        try initCore(self, self.cls_method_dict, self.cls_object, "MethodDictionary", 3);
        try initCore(self, self.cls_compiled_method, self.cls_object, "CompiledMethod", 3);

        self.cls_magnitude = try self.makeClass("Magnitude", self.cls_object, 0);
        self.cls_number = try self.makeClass("Number", self.cls_magnitude, 0);
        self.cls_small_int = try self.makeClass("SmallInteger", self.cls_number, 0);
        mem.cls_small_int = self.cls_small_int;

        self.cls_boolean = try self.makeClass("Boolean", self.cls_object, 0);
        self.cls_true = try self.makeClass("True", self.cls_boolean, 0);
        self.cls_false = try self.makeClass("False", self.cls_boolean, 0);
        self.cls_undefined = try self.makeClass("UndefinedObject", self.cls_object, 0);

        mem.setClass(oop.NIL_OOP, self.cls_undefined);
        mem.setClass(oop.FALSE_OOP, self.cls_false);
        mem.setClass(oop.TRUE_OOP, self.cls_true);

        self.cls_method_ctx = try self.makeClass("MethodContext", self.cls_object, 5);
        self.cls_block_ctx = try self.makeClass("BlockContext", self.cls_object, 6);
        self.cls_point = try self.makeClass("Point", self.cls_object, 2); // [0]=x, [1]=y
        self.cls_rectangle = try self.makeClass("Rectangle", self.cls_object, 2); // [0]=origin, [1]=corner
        self.cls_proxy = try self.makeClass("ProxyObject", self.cls_object, 2); // [0]=target, [1]=callCount
        self.cls_message = try self.makeClass("Message", self.cls_object, 2); // [0]=selector, [1]=arguments

        self.sym_dnu = try self.intern("doesNotUnderstand:");

        // Install Bluebook 32 special selectors (176..207)
        const specs = [_]struct { name: []const u8, args: u8 }{
            .{ .name = "+", .args = 1 },          // 0 (176)
            .{ .name = "-", .args = 1 },          // 1 (177)
            .{ .name = "<", .args = 1 },          // 2 (178)
            .{ .name = ">", .args = 1 },          // 3 (179)
            .{ .name = "<=", .args = 1 },         // 4 (180)
            .{ .name = ">=", .args = 1 },         // 5 (181)
            .{ .name = "=", .args = 1 },          // 6 (182)
            .{ .name = "~=", .args = 1 },         // 7 (183)
            .{ .name = "*", .args = 1 },          // 8 (184)
            .{ .name = "/", .args = 1 },          // 9 (185)
            .{ .name = "\\\\", .args = 1 },       // 10 (186)
            .{ .name = "@", .args = 1 },          // 11 (187)
            .{ .name = "bitShift:", .args = 1 },  // 12 (188)
            .{ .name = "//", .args = 1 },         // 13 (189)
            .{ .name = "bitAnd:", .args = 1 },    // 14 (190)
            .{ .name = "bitOr:", .args = 1 },     // 15 (191)
            .{ .name = "at:", .args = 1 },        // 16 (192)
            .{ .name = "at:put:", .args = 2 },    // 17 (193)
            .{ .name = "size", .args = 0 },       // 18 (194)
            .{ .name = "next", .args = 0 },       // 19 (195)
            .{ .name = "nextPut:", .args = 1 },   // 20 (196)
            .{ .name = "atEnd", .args = 0 },      // 21 (197)
            .{ .name = "==", .args = 1 },         // 22 (198)
            .{ .name = "class", .args = 0 },      // 23 (199)
            .{ .name = "blockCopy:", .args = 1 }, // 24 (200)
            .{ .name = "value", .args = 0 },      // 25 (201)
            .{ .name = "value:", .args = 1 },     // 26 (202)
            .{ .name = "do:", .args = 1 },        // 27 (203)
            .{ .name = "new", .args = 0 },        // 28 (204)
            .{ .name = "new:", .args = 1 },       // 29 (205)
            .{ .name = "x", .args = 0 },          // 30 (206)
            .{ .name = "y", .args = 0 },          // 31 (207)
        };
        for (specs, 0..) |sp, i| {
            self.special_selectors[i] = try self.intern(sp.name);
            self.special_arg_counts[i] = sp.args;
        }

        // Install primitive methods on core classes
        try self.installPrim(self.cls_object, "==", 1, PRIM_IDENT_EQ);
        try self.installPrim(self.cls_object, "class", 0, PRIM_CLASS);
        try self.installPrim(self.cls_behavior, "new", 0, PRIM_NEW);
        try self.installPrim(self.cls_behavior, "new:", 1, PRIM_NEW_SIZE);
        try self.installPrim(self.cls_small_int, "+", 1, PRIM_ADD);
        try self.installPrim(self.cls_small_int, "-", 1, PRIM_SUB);
        try self.installPrim(self.cls_small_int, "<", 1, PRIM_LT);
        try self.installPrim(self.cls_small_int, ">", 1, PRIM_GT);
        try self.installPrim(self.cls_small_int, "<=", 1, PRIM_LE);
        try self.installPrim(self.cls_small_int, ">=", 1, PRIM_GE);
        try self.installPrim(self.cls_small_int, "=", 1, PRIM_EQ);
        try self.installPrim(self.cls_small_int, "~=", 1, PRIM_NE);
        try self.installPrim(self.cls_small_int, "*", 1, PRIM_MUL);
        try self.installPrim(self.cls_small_int, "/", 1, PRIM_DIV);
        try self.installPrim(self.cls_small_int, "//", 1, PRIM_QUO);
        try self.installPrim(self.cls_small_int, "\\\\", 1, PRIM_MOD);
        try self.installPrim(self.cls_small_int, "@", 1, PRIM_MAKE_POINT);
        try self.installPrim(self.cls_small_int, "bitAnd:", 1, PRIM_BIT_AND);
        try self.installPrim(self.cls_small_int, "bitOr:", 1, PRIM_BIT_OR);
        try self.installPrim(self.cls_small_int, "bitShift:", 1, PRIM_BIT_SHIFT);
        try self.installPrim(self.cls_array, "at:", 1, PRIM_AT);
        try self.installPrim(self.cls_array, "at:put:", 2, PRIM_AT_PUT);
        try self.installPrim(self.cls_array, "size", 0, PRIM_SIZE);
        try self.installPrim(self.cls_block_ctx, "value", 0, PRIM_VALUE);
        try self.installPrim(self.cls_block_ctx, "value:", 1, PRIM_VALUE_ARG);
    }
};
