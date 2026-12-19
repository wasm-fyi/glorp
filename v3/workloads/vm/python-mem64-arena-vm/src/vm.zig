const std = @import("std");
const arena_mod = @import("arena.zig");
const objects = @import("objects.zig");
const bc = @import("bytecode.zig");

const Arena = arena_mod.Arena;
const PyVal = arena_mod.PyVal;
const PyStr = objects.PyStr;
const PyList = objects.PyList;
const PyTuple = objects.PyTuple;
const PyDict = objects.PyDict;
const PyRange = objects.PyRange;
const PyIter = objects.PyIter;
const PyCode = objects.PyCode;
const PyFunction = objects.PyFunction;
const PyClass = objects.PyClass;
const PyInstance = objects.PyInstance;
const PyBoundMethod = objects.PyBoundMethod;
const Op = bc.Op;
const Instr = bc.Instr;
const CmpKind = bc.CmpKind;
const BuiltinId = bc.BuiltinId;

pub const MAX_STACK = 4096;
pub const MAX_FRAMES = 256;
pub const MAX_LOCALS = 64;
pub const MAX_HANDLERS = 32;

pub const ExceptHandler = struct {
    handler_pc: usize = 0,
    stack_sp: usize = 0,
};

pub const Frame = struct {
    code: *PyCode = undefined,
    return_pc: usize = 0,
    base_sp: usize = 0,
    locals: [MAX_LOCALS]PyVal = @splat(PyVal.NONE),
    handlers: [MAX_HANDLERS]ExceptHandler = undefined,
    handler_depth: usize = 0,
    is_init_call: bool = false,
    init_self: PyVal = PyVal.NONE,
};

pub const VM = struct {
    arena: *Arena,
    globals: *PyDict,
    stack: [MAX_STACK]PyVal = @splat(PyVal.NONE),
    sp: usize = 0,
    frames: [MAX_FRAMES]Frame = undefined,
    fp: usize = 0,
    ops_executed: u64 = 0,
    exceptions_caught: u64 = 0,
    last_result: PyVal = PyVal.NONE,

    pub fn init(self: *VM, arena: *Arena) void {
        self.arena = arena;
        self.globals = PyDict.create(arena, 64);
        self.sp = 0;
        self.fp = 0;
        self.ops_executed = 0;
        self.exceptions_caught = 0;
        self.last_result = PyVal.NONE;
        self.registerBuiltins();
    }

    fn registerBuiltin(self: *VM, name: []const u8, id: BuiltinId) void {
        const s = self.arena.internString(name);
        self.globals.set(self.arena, PyVal.fromObj(&s.header), PyVal.fromBuiltin(@intFromEnum(id)));
    }

    fn registerBuiltins(self: *VM) void {
        self.registerBuiltin("len", .len);
        self.registerBuiltin("range", .range);
        self.registerBuiltin("abs", .abs);
        self.registerBuiltin("min", .min);
        self.registerBuiltin("max", .max);
        self.registerBuiltin("sum", .sum);
        self.registerBuiltin("sorted", .sorted);
        self.registerBuiltin("hash", .hash);
        self.registerBuiltin("int", .int_fn);
        self.registerBuiltin("str", .str_fn);
        self.registerBuiltin("list", .list_fn);
        self.registerBuiltin("dict", .dict_fn);
        self.registerBuiltin("isinstance", .isinstance);
        self.registerBuiltin("enumerate", .enumerate);
        self.registerBuiltin("zip", .zip);
        self.registerBuiltin("ord", .ord);
        self.registerBuiltin("chr", .chr);
        self.registerBuiltin("gc_collect", .gc_collect);
    }

    pub inline fn push(self: *VM, v: PyVal) void {
        if (self.sp < MAX_STACK) {
            self.stack[self.sp] = v;
            self.sp += 1;
        }
    }

    pub inline fn pop(self: *VM) PyVal {
        if (self.sp == 0) return PyVal.NONE;
        self.sp -= 1;
        return self.stack[self.sp];
    }

    pub inline fn peek(self: *const VM) PyVal {
        if (self.sp == 0) return PyVal.NONE;
        return self.stack[self.sp - 1];
    }

    pub fn collectGarbage(self: *VM) u64 {
        self.arena.markInterns();
        objects.markObj(&self.globals.header);
        for (self.stack[0..self.sp]) |v| objects.markVal(v);
        var fi: usize = 0;
        while (fi <= self.fp and fi < MAX_FRAMES) : (fi += 1) {
            const fr = &self.frames[fi];
            objects.markObj(&fr.code.header);
            objects.markVal(fr.init_self);
            const nloc = @min(@as(usize, fr.code.num_locals), MAX_LOCALS);
            for (fr.locals[0..nloc]) |lv| objects.markVal(lv);
        }
        return self.arena.sweepUnmarked();
    }

    pub fn execute(self: *VM, code: *PyCode) u64 {
        self.sp = 0;
        self.fp = 0;
        self.frames[0] = .{
            .code = code,
            .return_pc = 0,
            .base_sp = 0,
            .handler_depth = 0,
        };
        const first_op = code.code[0].op;
        return DISPATCH[first_op](self, &self.frames[0], 0);
    }

    pub fn getGlobalInt(self: *const VM, name: []const u8) i64 {
        const s = self.arena.internString(name);
        if (self.globals.get(PyVal.fromObj(&s.header))) |v| return v.asInt();
        return 0;
    }
};

const Handler = *const fn (vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64;

inline fn dispatchNext(vm: *VM, frame: *Frame, next_pc: usize) u64 {
    vm.ops_executed +%= 1;
    const op = frame.code.code[next_pc].op;
    return @call(.always_tail, DISPATCH[op], .{ vm, frame, next_pc });
}

inline fn unwindException(vm: *VM, exc_val: PyVal) u64 {
    vm.exceptions_caught +%= 1;
    while (true) {
        const fr = &vm.frames[vm.fp];
        if (fr.handler_depth > 0) {
            fr.handler_depth -= 1;
            const h = fr.handlers[fr.handler_depth];
            vm.sp = h.stack_sp;
            vm.push(exc_val);
            return dispatchNext(vm, fr, h.handler_pc);
        }
        if (vm.fp == 0) {
            vm.last_result = exc_val;
            return vm.ops_executed;
        }
        vm.sp = fr.base_sp;
        vm.fp -= 1;
    }
}

fn opNop(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    return dispatchNext(vm, frame, pc + 1);
}

fn opLoadConst(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const arg = frame.code.code[pc].arg;
    vm.push(frame.code.consts[arg]);
    return dispatchNext(vm, frame, pc + 1);
}

fn opLoadFast(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const slot = frame.code.code[pc].arg;
    vm.push(frame.locals[slot]);
    return dispatchNext(vm, frame, pc + 1);
}

fn opStoreFast(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const slot = frame.code.code[pc].arg;
    frame.locals[slot] = vm.pop();
    return dispatchNext(vm, frame, pc + 1);
}

fn opLoadGlobal(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const ni = frame.code.code[pc].arg;
    const name = frame.code.names[ni];
    const val = vm.globals.get(PyVal.fromObj(&name.header)) orelse PyVal.NONE;
    vm.push(val);
    return dispatchNext(vm, frame, pc + 1);
}

fn opStoreGlobal(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const ni = frame.code.code[pc].arg;
    const name = frame.code.names[ni];
    vm.globals.set(vm.arena, PyVal.fromObj(&name.header), vm.pop());
    return dispatchNext(vm, frame, pc + 1);
}

fn opLoadAttr(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const ni = frame.code.code[pc].arg;
    const attr = frame.code.names[ni];
    const obj_val = vm.pop();
    var res = PyVal.NONE;
    if (obj_val.asObj()) |hdr| {
        switch (hdr.kind) {
            .instance => {
                const inst: *PyInstance = @fieldParentPtr("header", hdr);
                if (inst.attrs.get(PyVal.fromObj(&attr.header))) |v| {
                    res = v;
                } else if (inst.class.lookupMethod(attr)) |mv| {
                    if (mv.asObj()) |mh| {
                        if (mh.kind == .func) {
                            const f: *PyFunction = @fieldParentPtr("header", mh);
                            const bm = PyBoundMethod.create(vm.arena, obj_val, f);
                            res = PyVal.fromObj(&bm.header);
                        } else {
                            res = mv;
                        }
                    }
                }
            },
            .class => {
                const cls: *PyClass = @fieldParentPtr("header", hdr);
                if (cls.lookupMethod(attr)) |mv| res = mv;
            },
            else => {},
        }
    }
    vm.push(res);
    return dispatchNext(vm, frame, pc + 1);
}

fn opStoreAttr(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const ni = frame.code.code[pc].arg;
    const attr = frame.code.names[ni];
    const val = vm.pop();
    const obj_val = vm.pop();
    if (obj_val.asObj()) |hdr| {
        if (hdr.kind == .instance) {
            const inst: *PyInstance = @fieldParentPtr("header", hdr);
            inst.attrs.set(vm.arena, PyVal.fromObj(&attr.header), val);
        } else if (hdr.kind == .class) {
            const cls: *PyClass = @fieldParentPtr("header", hdr);
            cls.methods.set(vm.arena, PyVal.fromObj(&attr.header), val);
        }
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryAdd(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop();
    const a = vm.pop();
    if ((a.tag == .int or a.tag == .bool_val) and (b.tag == .int or b.tag == .bool_val)) {
        vm.push(PyVal.fromInt(a.asInt() +% b.asInt()));
    } else if (a.tag == .obj and b.tag == .obj) {
        const ha = a.asObj().?;
        const hb = b.asObj().?;
        if (ha.kind == .str and hb.kind == .str) {
            const sa: *PyStr = @fieldParentPtr("header", ha);
            const sb: *PyStr = @fieldParentPtr("header", hb);
            const out = PyStr.concat(vm.arena, sa, sb);
            vm.push(PyVal.fromObj(&out.header));
        } else if (ha.kind == .list and hb.kind == .list) {
            const la: *PyList = @fieldParentPtr("header", ha);
            const lb: *PyList = @fieldParentPtr("header", hb);
            const out = PyList.create(vm.arena, la.len + lb.len);
            out.extend(vm.arena, la.slice());
            out.extend(vm.arena, lb.slice());
            vm.push(PyVal.fromObj(&out.header));
        } else {
            vm.push(PyVal.fromInt(0));
        }
    } else {
        vm.push(PyVal.fromInt(0));
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinarySub(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop();
    const a = vm.pop();
    vm.push(PyVal.fromInt(a.asInt() -% b.asInt()));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryMul(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop();
    const a = vm.pop();
    if (a.tag == .obj) {
        const ha = a.asObj().?;
        const times_i = b.asInt();
        const times: usize = if (times_i <= 0) 0 else @intCast(times_i);
        if (ha.kind == .list) {
            const la: *PyList = @fieldParentPtr("header", ha);
            const out = PyList.create(vm.arena, la.len * times);
            for (0..times) |_| out.extend(vm.arena, la.slice());
            vm.push(PyVal.fromObj(&out.header));
            return dispatchNext(vm, frame, pc + 1);
        }
    }
    vm.push(PyVal.fromInt(a.asInt() *% b.asInt()));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryFloorDiv(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    if (b == 0) {
        return unwindException(vm, PyVal.fromInt(1001)); // ZeroDivisionError code
    }
    vm.push(PyVal.fromInt(@divFloor(a, b)));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryMod(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    if (b == 0) {
        return unwindException(vm, PyVal.fromInt(1002));
    }
    vm.push(PyVal.fromInt(@mod(a, b)));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryPow(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const exp_i = vm.pop().asInt();
    var base = vm.pop().asInt();
    if (exp_i < 0) {
        vm.push(PyVal.fromInt(0));
        return dispatchNext(vm, frame, pc + 1);
    }
    var exp: u64 = @intCast(exp_i);
    var res: i64 = 1;
    while (exp > 0) : (exp >>= 1) {
        if ((exp & 1) != 0) res = res *% base;
        base = base *% base;
    }
    vm.push(PyVal.fromInt(res));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryAnd(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    vm.push(PyVal.fromInt(a & b));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryOr(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    vm.push(PyVal.fromInt(a | b));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryXor(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    vm.push(PyVal.fromInt(a ^ b));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryLshift(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    const sh: u6 = @intCast(@as(u64, @bitCast(b)) & 63);
    vm.push(PyVal.fromInt(a << sh));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBinaryRshift(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const b = vm.pop().asInt();
    const a = vm.pop().asInt();
    const sh: u6 = @intCast(@as(u64, @bitCast(b)) & 63);
    vm.push(PyVal.fromInt(a >> sh));
    return dispatchNext(vm, frame, pc + 1);
}

fn opUnaryNeg(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const a = vm.pop().asInt();
    vm.push(PyVal.fromInt(0 -% a));
    return dispatchNext(vm, frame, pc + 1);
}

fn opUnaryNot(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const a = vm.pop();
    vm.push(PyVal.fromBool(!a.isTruthy()));
    return dispatchNext(vm, frame, pc + 1);
}

fn opUnaryInvert(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const a = vm.pop().asInt();
    vm.push(PyVal.fromInt(~a));
    return dispatchNext(vm, frame, pc + 1);
}

fn containsVal(haystack: PyVal, needle: PyVal) bool {
    const hdr = haystack.asObj() orelse return false;
    switch (hdr.kind) {
        .dict => {
            const d: *PyDict = @fieldParentPtr("header", hdr);
            return d.get(needle) != null;
        },
        .list => {
            const l: *PyList = @fieldParentPtr("header", hdr);
            for (l.slice()) |v| {
                if (PyVal.eql(v, needle)) return true;
            }
            return false;
        },
        .tuple => {
            const t: *PyTuple = @fieldParentPtr("header", hdr);
            for (t.slice()) |v| {
                if (PyVal.eql(v, needle)) return true;
            }
            return false;
        },
        .str => {
            const s: *PyStr = @fieldParentPtr("header", hdr);
            const nh = needle.asObj() orelse return false;
            if (nh.kind != .str) return false;
            const ns: *PyStr = @fieldParentPtr("header", nh);
            return std.mem.indexOf(u8, s.bytes(), ns.bytes()) != null;
        },
        else => return false,
    }
}

fn opCompare(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const kind: CmpKind = @enumFromInt(frame.code.code[pc].arg);
    const b = vm.pop();
    const a = vm.pop();
    const res: bool = switch (kind) {
        .eq => PyVal.eql(a, b),
        .ne => !PyVal.eql(a, b),
        .lt => objects.pyValCompare(a, b) < 0,
        .le => objects.pyValCompare(a, b) <= 0,
        .gt => objects.pyValCompare(a, b) > 0,
        .ge => objects.pyValCompare(a, b) >= 0,
        .in_op => containsVal(b, a),
        .not_in => !containsVal(b, a),
        .is_op => a.tag == b.tag and a.payload == b.payload,
    };
    vm.push(PyVal.fromBool(res));
    return dispatchNext(vm, frame, pc + 1);
}

fn opPopTop(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    _ = vm.pop();
    return dispatchNext(vm, frame, pc + 1);
}

fn opDupTop(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    vm.push(vm.peek());
    return dispatchNext(vm, frame, pc + 1);
}

fn opRotTwo(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    if (vm.sp >= 2) {
        const tmp = vm.stack[vm.sp - 1];
        vm.stack[vm.sp - 1] = vm.stack[vm.sp - 2];
        vm.stack[vm.sp - 2] = tmp;
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opJumpAbs(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const target: usize = frame.code.code[pc].arg;
    return dispatchNext(vm, frame, target);
}

fn opPopJumpIfFalse(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const cond = vm.pop();
    const target: usize = if (!cond.isTruthy()) frame.code.code[pc].arg else pc + 1;
    return dispatchNext(vm, frame, target);
}

fn opPopJumpIfTrue(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const cond = vm.pop();
    const target: usize = if (cond.isTruthy()) frame.code.code[pc].arg else pc + 1;
    return dispatchNext(vm, frame, target);
}

fn opJumpIfFalseOrPop(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const cond = vm.peek();
    if (!cond.isTruthy()) {
        return dispatchNext(vm, frame, frame.code.code[pc].arg);
    }
    _ = vm.pop();
    return dispatchNext(vm, frame, pc + 1);
}

fn opJumpIfTrueOrPop(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const cond = vm.peek();
    if (cond.isTruthy()) {
        return dispatchNext(vm, frame, frame.code.code[pc].arg);
    }
    _ = vm.pop();
    return dispatchNext(vm, frame, pc + 1);
}

fn opGetIter(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const seq = vm.pop();
    if (PyIter.fromVal(vm.arena, seq)) |it| {
        vm.push(PyVal.fromObj(&it.header));
    } else {
        vm.push(PyVal.NONE);
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opForIter(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const top = vm.peek();
    if (top.asObj()) |hdr| {
        if (hdr.kind == .iter) {
            const it: *PyIter = @fieldParentPtr("header", hdr);
            if (it.next(vm.arena)) |val| {
                vm.push(val);
                return dispatchNext(vm, frame, pc + 1);
            }
        }
    }
    _ = vm.pop(); // exhausted iterator
    return dispatchNext(vm, frame, frame.code.code[pc].arg);
}

fn opBuildList(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const n: usize = frame.code.code[pc].arg;
    const lst = PyList.create(vm.arena, n);
    if (n > 0 and vm.sp >= n) {
        const start = vm.sp - n;
        lst.extend(vm.arena, vm.stack[start..vm.sp]);
        vm.sp = start;
    }
    vm.push(PyVal.fromObj(&lst.header));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBuildTuple(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const n: usize = frame.code.code[pc].arg;
    const start = if (vm.sp >= n) vm.sp - n else 0;
    const tup = PyTuple.create(vm.arena, vm.stack[start..vm.sp]);
    vm.sp = start;
    vm.push(PyVal.fromObj(&tup.header));
    return dispatchNext(vm, frame, pc + 1);
}

fn opBuildMap(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const pairs: usize = frame.code.code[pc].arg;
    const d = PyDict.create(vm.arena, pairs * 2 + 8);
    const total = pairs * 2;
    if (total > 0 and vm.sp >= total) {
        const start = vm.sp - total;
        var i: usize = 0;
        while (i < total) : (i += 2) {
            d.set(vm.arena, vm.stack[start + i], vm.stack[start + i + 1]);
        }
        vm.sp = start;
    }
    vm.push(PyVal.fromObj(&d.header));
    return dispatchNext(vm, frame, pc + 1);
}

fn normIdx(idx: i64, len: usize) ?usize {
    const slen: i64 = @intCast(len);
    const adj = if (idx < 0) slen + idx else idx;
    if (adj < 0 or adj >= slen) return null;
    return @intCast(adj);
}

fn opBinarySubscr(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const key = vm.pop();
    const obj = vm.pop();
    const hdr = obj.asObj() orelse return unwindException(vm, PyVal.fromInt(1003));
    switch (hdr.kind) {
        .list => {
            const l: *PyList = @fieldParentPtr("header", hdr);
            const idx = normIdx(key.asInt(), l.len) orelse return unwindException(vm, PyVal.fromInt(1004));
            vm.push(l.items[idx]);
        },
        .tuple => {
            const t: *PyTuple = @fieldParentPtr("header", hdr);
            const idx = normIdx(key.asInt(), t.len) orelse return unwindException(vm, PyVal.fromInt(1004));
            vm.push(t.items[idx]);
        },
        .dict => {
            const d: *PyDict = @fieldParentPtr("header", hdr);
            const v = d.get(key) orelse return unwindException(vm, PyVal.fromInt(1005));
            vm.push(v);
        },
        .str => {
            const s: *PyStr = @fieldParentPtr("header", hdr);
            const idx = normIdx(key.asInt(), s.len) orelse return unwindException(vm, PyVal.fromInt(1004));
            const ch = vm.arena.internString(s.data[idx .. idx + 1]);
            vm.push(PyVal.fromObj(&ch.header));
        },
        else => vm.push(PyVal.NONE),
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opStoreSubscr(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const val = vm.pop();
    const key = vm.pop();
    const obj = vm.pop();
    if (obj.asObj()) |hdr| {
        switch (hdr.kind) {
            .list => {
                const l: *PyList = @fieldParentPtr("header", hdr);
                if (normIdx(key.asInt(), l.len)) |idx| {
                    l.items[idx] = val;
                } else {
                    return unwindException(vm, PyVal.fromInt(1004));
                }
            },
            .dict => {
                const d: *PyDict = @fieldParentPtr("header", hdr);
                d.set(vm.arena, key, val);
            },
            else => {},
        }
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn clampSlice(v: PyVal, len: usize, default_val: usize) usize {
    if (v.tag == .none) return default_val;
    const slen: i64 = @intCast(len);
    var x = v.asInt();
    if (x < 0) x += slen;
    if (x < 0) return 0;
    if (x > slen) return len;
    return @intCast(x);
}

fn opSlice(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const stop_v = vm.pop();
    const start_v = vm.pop();
    const obj = vm.pop();
    if (obj.asObj()) |hdr| {
        switch (hdr.kind) {
            .list => {
                const l: *PyList = @fieldParentPtr("header", hdr);
                const s = clampSlice(start_v, l.len, 0);
                const e = clampSlice(stop_v, l.len, l.len);
                const out = PyList.create(vm.arena, if (e > s) e - s else 0);
                if (e > s) out.extend(vm.arena, l.items[s..e]);
                vm.push(PyVal.fromObj(&out.header));
            },
            .tuple => {
                const t: *PyTuple = @fieldParentPtr("header", hdr);
                const s = clampSlice(start_v, t.len, 0);
                const e = clampSlice(stop_v, t.len, t.len);
                const out = PyTuple.create(vm.arena, if (e > s) t.items[s..e] else &.{});
                vm.push(PyVal.fromObj(&out.header));
            },
            .str => {
                const st: *PyStr = @fieldParentPtr("header", hdr);
                const s = clampSlice(start_v, st.len, 0);
                const e = clampSlice(stop_v, st.len, st.len);
                const out = vm.arena.internString(if (e > s) st.data[s..e] else "");
                vm.push(PyVal.fromObj(&out.header));
            },
            else => vm.push(PyVal.NONE),
        }
    } else {
        vm.push(PyVal.NONE);
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn invokeBuiltin(vm: *VM, bid: BuiltinId, args: []const PyVal) PyVal {
    switch (bid) {
        .len => {
            if (args.len == 0) return PyVal.fromInt(0);
            const hdr = args[0].asObj() orelse return PyVal.fromInt(0);
            const n: usize = switch (hdr.kind) {
                .str => (@as(*PyStr, @fieldParentPtr("header", hdr))).len,
                .list => (@as(*PyList, @fieldParentPtr("header", hdr))).len,
                .tuple => (@as(*PyTuple, @fieldParentPtr("header", hdr))).len,
                .dict => (@as(*PyDict, @fieldParentPtr("header", hdr))).len,
                .range => (@as(*PyRange, @fieldParentPtr("header", hdr))).count(),
                else => 0,
            };
            return PyVal.fromInt(@intCast(n));
        },
        .range => {
            var start: i64 = 0;
            var stop: i64 = 0;
            var step: i64 = 1;
            if (args.len == 1) {
                stop = args[0].asInt();
            } else if (args.len == 2) {
                start = args[0].asInt();
                stop = args[1].asInt();
            } else if (args.len >= 3) {
                start = args[0].asInt();
                stop = args[1].asInt();
                step = args[2].asInt();
            }
            const r = PyRange.create(vm.arena, start, stop, step);
            return PyVal.fromObj(&r.header);
        },
        .abs => {
            if (args.len == 0) return PyVal.fromInt(0);
            const x = args[0].asInt();
            return PyVal.fromInt(if (x < 0) 0 -% x else x);
        },
        .min => {
            if (args.len == 0) return PyVal.NONE;
            if (args.len == 1) {
                if (args[0].asObj()) |hdr| {
                    if (hdr.kind == .list) {
                        const l: *PyList = @fieldParentPtr("header", hdr);
                        if (l.len == 0) return PyVal.NONE;
                        var best = l.items[0];
                        for (l.slice()[1..]) |v| {
                            if (objects.pyValCompare(v, best) < 0) best = v;
                        }
                        return best;
                    }
                }
                return args[0];
            }
            var best = args[0];
            for (args[1..]) |v| {
                if (objects.pyValCompare(v, best) < 0) best = v;
            }
            return best;
        },
        .max => {
            if (args.len == 0) return PyVal.NONE;
            if (args.len == 1) {
                if (args[0].asObj()) |hdr| {
                    if (hdr.kind == .list) {
                        const l: *PyList = @fieldParentPtr("header", hdr);
                        if (l.len == 0) return PyVal.NONE;
                        var best = l.items[0];
                        for (l.slice()[1..]) |v| {
                            if (objects.pyValCompare(v, best) > 0) best = v;
                        }
                        return best;
                    }
                }
                return args[0];
            }
            var best = args[0];
            for (args[1..]) |v| {
                if (objects.pyValCompare(v, best) > 0) best = v;
            }
            return best;
        },
        .sum => {
            if (args.len == 0) return PyVal.fromInt(0);
            var total: i64 = if (args.len >= 2) args[1].asInt() else 0;
            if (PyIter.fromVal(vm.arena, args[0])) |it| {
                while (it.next(vm.arena)) |v| total +%= v.asInt();
            }
            return PyVal.fromInt(total);
        },
        .sorted => {
            if (args.len == 0) return PyVal.fromObj(&(PyList.create(vm.arena, 0)).header);
            const out = PyList.create(vm.arena, 8);
            if (PyIter.fromVal(vm.arena, args[0])) |it| {
                while (it.next(vm.arena)) |v| out.append(vm.arena, v);
            }
            out.sortAsc();
            return PyVal.fromObj(&out.header);
        },
        .hash => {
            if (args.len == 0) return PyVal.fromInt(0);
            return PyVal.fromInt(@bitCast(args[0].hashVal() & 0x7fffffffffffffff));
        },
        .int_fn => {
            if (args.len == 0) return PyVal.fromInt(0);
            if (args[0].tag == .int or args[0].tag == .bool_val) return PyVal.fromInt(args[0].asInt());
            if (args[0].asObj()) |hdr| {
                if (hdr.kind == .str) {
                    const s: *PyStr = @fieldParentPtr("header", hdr);
                    var v: i64 = 0;
                    var neg = false;
                    var i: usize = 0;
                    const bs = s.bytes();
                    if (i < bs.len and bs[i] == '-') {
                        neg = true;
                        i += 1;
                    }
                    while (i < bs.len and bs[i] >= '0' and bs[i] <= '9') : (i += 1) {
                        v = v *% 10 +% @as(i64, bs[i] - '0');
                    }
                    return PyVal.fromInt(if (neg) 0 -% v else v);
                }
            }
            return PyVal.fromInt(0);
        },
        .str_fn => {
            if (args.len == 0) return PyVal.fromObj(&(vm.arena.internString("")).header);
            if (args[0].asObj()) |hdr| {
                if (hdr.kind == .str) return args[0];
            }
            var buf: [32]u8 = undefined;
            const x = args[0].asInt();
            const neg = x < 0;
            var ux: u64 = if (neg) @intCast(0 -% x) else @intCast(x);
            var pos: usize = buf.len;
            if (ux == 0) {
                pos -= 1;
                buf[pos] = '0';
            } else {
                while (ux > 0) : (ux /= 10) {
                    pos -= 1;
                    buf[pos] = @intCast('0' + (ux % 10));
                }
                if (neg) {
                    pos -= 1;
                    buf[pos] = '-';
                }
            }
            const s = vm.arena.internString(buf[pos..]);
            return PyVal.fromObj(&s.header);
        },
        .list_fn => {
            const out = PyList.create(vm.arena, 8);
            if (args.len > 0) {
                if (PyIter.fromVal(vm.arena, args[0])) |it| {
                    while (it.next(vm.arena)) |v| out.append(vm.arena, v);
                }
            }
            return PyVal.fromObj(&out.header);
        },
        .dict_fn => {
            const d = PyDict.create(vm.arena, 8);
            return PyVal.fromObj(&d.header);
        },
        .isinstance => {
            if (args.len < 2) return PyVal.FALSE;
            const oh = args[0].asObj() orelse return PyVal.FALSE;
            const ch = args[1].asObj() orelse return PyVal.FALSE;
            if (oh.kind != .instance or ch.kind != .class) return PyVal.FALSE;
            const inst: *PyInstance = @fieldParentPtr("header", oh);
            const target: *PyClass = @fieldParentPtr("header", ch);
            var cur: ?*PyClass = inst.class;
            while (cur) |c| {
                if (c == target) return PyVal.TRUE;
                cur = c.base;
            }
            return PyVal.FALSE;
        },
        .enumerate => {
            const out = PyList.create(vm.arena, 8);
            if (args.len > 0) {
                var idx: i64 = if (args.len >= 2) args[1].asInt() else 0;
                if (PyIter.fromVal(vm.arena, args[0])) |it| {
                    while (it.next(vm.arena)) |v| {
                        const pair = [_]PyVal{ PyVal.fromInt(idx), v };
                        const tup = PyTuple.create(vm.arena, &pair);
                        out.append(vm.arena, PyVal.fromObj(&tup.header));
                        idx +%= 1;
                    }
                }
            }
            return PyVal.fromObj(&out.header);
        },
        .zip => {
            const out = PyList.create(vm.arena, 8);
            if (args.len >= 2) {
                const it1 = PyIter.fromVal(vm.arena, args[0]);
                const it2 = PyIter.fromVal(vm.arena, args[1]);
                if (it1 != null and it2 != null) {
                    while (true) {
                        const v1 = it1.?.next(vm.arena) orelse break;
                        const v2 = it2.?.next(vm.arena) orelse break;
                        const pair = [_]PyVal{ v1, v2 };
                        const tup = PyTuple.create(vm.arena, &pair);
                        out.append(vm.arena, PyVal.fromObj(&tup.header));
                    }
                }
            }
            return PyVal.fromObj(&out.header);
        },
        .ord => {
            if (args.len == 0) return PyVal.fromInt(0);
            if (args[0].asObj()) |hdr| {
                if (hdr.kind == .str) {
                    const s: *PyStr = @fieldParentPtr("header", hdr);
                    if (s.len > 0) return PyVal.fromInt(@intCast(s.data[0]));
                }
            }
            return PyVal.fromInt(0);
        },
        .chr => {
            if (args.len == 0) return PyVal.fromObj(&(vm.arena.internString("")).header);
            const ch_b = [_]u8{@intCast(@as(u64, @bitCast(args[0].asInt())) & 0x7f)};
            return PyVal.fromObj(&(vm.arena.internString(&ch_b)).header);
        },
        .gc_collect => {
            return PyVal.fromInt(@intCast(vm.collectGarbage()));
        },
    }
}

inline fn pushCallFrame(
    vm: *VM,
    caller_frame: *Frame,
    return_pc: usize,
    func: *PyFunction,
    self_arg: ?PyVal,
    args: []const PyVal,
    is_init: bool,
) u64 {
    if (vm.fp + 1 >= MAX_FRAMES) {
        return unwindException(vm, PyVal.fromInt(1009)); // RecursionError
    }
    _ = caller_frame;
    vm.fp += 1;
    const new_frame = &vm.frames[vm.fp];
    new_frame.code = func.code;
    new_frame.return_pc = return_pc;
    new_frame.base_sp = vm.sp;
    new_frame.handler_depth = 0;
    new_frame.is_init_call = is_init;
    new_frame.init_self = self_arg orelse PyVal.NONE;

    const nloc = @min(@as(usize, func.code.num_locals), MAX_LOCALS);
    @memset(new_frame.locals[0..nloc], PyVal.NONE);

    var slot: usize = 0;
    if (self_arg) |sv| {
        if (slot < MAX_LOCALS) {
            new_frame.locals[slot] = sv;
            slot += 1;
        }
    }
    for (args) |a| {
        if (slot < MAX_LOCALS) {
            new_frame.locals[slot] = a;
            slot += 1;
        }
    }
    return dispatchNext(vm, new_frame, 0);
}

fn opCallFunction(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const argc: usize = frame.code.code[pc].arg;
    const args_start = vm.sp - argc;
    const callee = vm.stack[args_start - 1];
    // Copy args before adjusting sp
    var arg_buf: [16]PyVal = undefined;
    const ncopy = @min(argc, arg_buf.len);
    if (ncopy > 0) @memcpy(arg_buf[0..ncopy], vm.stack[args_start .. args_start + ncopy]);
    vm.sp = args_start - 1;

    if (callee.tag == .builtin) {
        const bid: BuiltinId = @enumFromInt(callee.payload);
        const res = invokeBuiltin(vm, bid, arg_buf[0..ncopy]);
        vm.push(res);
        return dispatchNext(vm, frame, pc + 1);
    }
    if (callee.asObj()) |hdr| {
        switch (hdr.kind) {
            .func => {
                const f: *PyFunction = @fieldParentPtr("header", hdr);
                return pushCallFrame(vm, frame, pc + 1, f, null, arg_buf[0..ncopy], false);
            },
            .bound_method => {
                const bm: *PyBoundMethod = @fieldParentPtr("header", hdr);
                return pushCallFrame(vm, frame, pc + 1, bm.func, bm.self_val, arg_buf[0..ncopy], false);
            },
            .class => {
                const cls: *PyClass = @fieldParentPtr("header", hdr);
                const inst = PyInstance.create(vm.arena, cls);
                const inst_val = PyVal.fromObj(&inst.header);
                const init_name = vm.arena.internString("__init__");
                if (cls.lookupMethod(init_name)) |init_m| {
                    if (init_m.asObj()) |mh| {
                        if (mh.kind == .func) {
                            const f: *PyFunction = @fieldParentPtr("header", mh);
                            return pushCallFrame(vm, frame, pc + 1, f, inst_val, arg_buf[0..ncopy], true);
                        }
                    }
                }
                vm.push(inst_val);
                return dispatchNext(vm, frame, pc + 1);
            },
            else => {},
        }
    }
    vm.push(PyVal.NONE);
    return dispatchNext(vm, frame, pc + 1);
}

fn invokeBuiltinMethod(vm: *VM, hdr: *arena_mod.ObjHeader, mname: *PyStr, args: []const PyVal) ?PyVal {
    const mn = mname.bytes();
    switch (hdr.kind) {
        .list => {
            const l: *PyList = @fieldParentPtr("header", hdr);
            if (std.mem.eql(u8, mn, "append")) {
                if (args.len > 0) l.append(vm.arena, args[0]);
                return PyVal.NONE;
            }
            if (std.mem.eql(u8, mn, "pop")) {
                if (args.len > 0) {
                    if (normIdx(args[0].asInt(), l.len)) |idx| {
                        const v = l.items[idx];
                        var i = idx;
                        while (i + 1 < l.len) : (i += 1) l.items[i] = l.items[i + 1];
                        l.len -= 1;
                        return v;
                    }
                }
                return l.pop();
            }
            if (std.mem.eql(u8, mn, "extend")) {
                if (args.len > 0) {
                    if (PyIter.fromVal(vm.arena, args[0])) |it| {
                        while (it.next(vm.arena)) |v| l.append(vm.arena, v);
                    }
                }
                return PyVal.NONE;
            }
            if (std.mem.eql(u8, mn, "sort")) {
                l.sortAsc();
                return PyVal.NONE;
            }
            if (std.mem.eql(u8, mn, "reverse")) {
                var lo: usize = 0;
                var hi: usize = l.len;
                while (lo + 1 < hi) {
                    hi -= 1;
                    const tmp = l.items[lo];
                    l.items[lo] = l.items[hi];
                    l.items[hi] = tmp;
                    lo += 1;
                }
                return PyVal.NONE;
            }
            if (std.mem.eql(u8, mn, "copy")) {
                const c = PyList.create(vm.arena, l.len);
                c.extend(vm.arena, l.slice());
                return PyVal.fromObj(&c.header);
            }
            return null;
        },
        .dict => {
            const d: *PyDict = @fieldParentPtr("header", hdr);
            if (std.mem.eql(u8, mn, "get")) {
                if (args.len == 0) return PyVal.NONE;
                const def = if (args.len >= 2) args[1] else PyVal.NONE;
                return d.get(args[0]) orelse def;
            }
            if (std.mem.eql(u8, mn, "pop")) {
                if (args.len == 0) return PyVal.NONE;
                const def = if (args.len >= 2) args[1] else PyVal.NONE;
                return d.remove(args[0]) orelse def;
            }
            if (std.mem.eql(u8, mn, "keys")) {
                const out = PyList.create(vm.arena, d.len);
                for (d.entries[0..d.cap]) |e| {
                    if (e.state == .used) out.append(vm.arena, e.key);
                }
                return PyVal.fromObj(&out.header);
            }
            if (std.mem.eql(u8, mn, "values")) {
                const out = PyList.create(vm.arena, d.len);
                for (d.entries[0..d.cap]) |e| {
                    if (e.state == .used) out.append(vm.arena, e.val);
                }
                return PyVal.fromObj(&out.header);
            }
            if (std.mem.eql(u8, mn, "items")) {
                const out = PyList.create(vm.arena, d.len);
                for (d.entries[0..d.cap]) |e| {
                    if (e.state == .used) {
                        const pair = [_]PyVal{ e.key, e.val };
                        const tup = PyTuple.create(vm.arena, &pair);
                        out.append(vm.arena, PyVal.fromObj(&tup.header));
                    }
                }
                return PyVal.fromObj(&out.header);
            }
            return null;
        },
        .str => {
            const s: *PyStr = @fieldParentPtr("header", hdr);
            if (std.mem.eql(u8, mn, "split")) {
                const out = PyList.create(vm.arena, 8);
                const bs = s.bytes();
                const sep: u8 = if (args.len > 0) blk: {
                    if (args[0].asObj()) |sh| {
                        if (sh.kind == .str) {
                            const ss: *PyStr = @fieldParentPtr("header", sh);
                            if (ss.len > 0) break :blk ss.data[0];
                        }
                    }
                    break :blk ' ';
                } else ' ';
                var i: usize = 0;
                while (i < bs.len) {
                    while (i < bs.len and bs[i] == sep) : (i += 1) {}
                    if (i >= bs.len) break;
                    const start = i;
                    while (i < bs.len and bs[i] != sep) : (i += 1) {}
                    const tok = vm.arena.internString(bs[start..i]);
                    out.append(vm.arena, PyVal.fromObj(&tok.header));
                }
                return PyVal.fromObj(&out.header);
            }
            if (std.mem.eql(u8, mn, "find")) {
                if (args.len == 0) return PyVal.fromInt(-1);
                if (args[0].asObj()) |nh| {
                    if (nh.kind == .str) {
                        const ns: *PyStr = @fieldParentPtr("header", nh);
                        if (std.mem.indexOf(u8, s.bytes(), ns.bytes())) |idx| {
                            return PyVal.fromInt(@intCast(idx));
                        }
                    }
                }
                return PyVal.fromInt(-1);
            }
            return null;
        },
        else => return null,
    }
}

fn opCallMethod(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const packed_arg = frame.code.code[pc].arg;
    const ni: usize = packed_arg >> 8;
    const argc: usize = packed_arg & 0xff;
    const mname = frame.code.names[ni];

    const args_start = vm.sp - argc;
    const recv = vm.stack[args_start - 1];
    var arg_buf: [16]PyVal = undefined;
    const ncopy = @min(argc, arg_buf.len);
    if (ncopy > 0) @memcpy(arg_buf[0..ncopy], vm.stack[args_start .. args_start + ncopy]);
    vm.sp = args_start - 1;

    if (recv.asObj()) |hdr| {
        if (hdr.kind == .instance) {
            const inst: *PyInstance = @fieldParentPtr("header", hdr);
            if (inst.class.lookupMethod(mname)) |mv| {
                if (mv.asObj()) |mh| {
                    if (mh.kind == .func) {
                        const f: *PyFunction = @fieldParentPtr("header", mh);
                        return pushCallFrame(vm, frame, pc + 1, f, recv, arg_buf[0..ncopy], false);
                    }
                }
            }
            if (inst.attrs.get(PyVal.fromObj(&mname.header))) |av| {
                if (av.asObj()) |ah| {
                    if (ah.kind == .func) {
                        const f: *PyFunction = @fieldParentPtr("header", ah);
                        return pushCallFrame(vm, frame, pc + 1, f, null, arg_buf[0..ncopy], false);
                    }
                }
            }
        } else if (invokeBuiltinMethod(vm, hdr, mname, arg_buf[0..ncopy])) |res| {
            vm.push(res);
            return dispatchNext(vm, frame, pc + 1);
        }
    }
    vm.push(PyVal.NONE);
    return dispatchNext(vm, frame, pc + 1);
}

fn opMakeFunction(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const ci = frame.code.code[pc].arg;
    const code_val = frame.code.consts[ci];
    const code_obj: *PyCode = @fieldParentPtr("header", code_val.asObj().?);
    const func = PyFunction.create(vm.arena, code_obj, &.{});
    vm.push(PyVal.fromObj(&func.header));
    return dispatchNext(vm, frame, pc + 1);
}

fn opLoadDeref(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    vm.push(frame.locals[frame.code.code[pc].arg]);
    return dispatchNext(vm, frame, pc + 1);
}

fn opStoreDeref(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    frame.locals[frame.code.code[pc].arg] = vm.pop();
    return dispatchNext(vm, frame, pc + 1);
}

fn opBuildClass(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const packed_arg = frame.code.code[pc].arg;
    const cname_idx: usize = packed_arg >> 12;
    const has_base: bool = ((packed_arg >> 11) & 1) != 0;
    const mcount: usize = packed_arg & 0x7ff;

    const cname = frame.code.names[cname_idx];
    const pair_vals = mcount * 2;
    const pairs_start = vm.sp - pair_vals;
    var base_cls: ?*PyClass = null;
    if (has_base) {
        const base_v = vm.stack[pairs_start - 1];
        if (base_v.asObj()) |bh| {
            if (bh.kind == .class) base_cls = @fieldParentPtr("header", bh);
        }
    }
    const cls = PyClass.create(vm.arena, cname, base_cls);
    var i: usize = 0;
    while (i < pair_vals) : (i += 2) {
        cls.methods.set(vm.arena, vm.stack[pairs_start + i], vm.stack[pairs_start + i + 1]);
    }
    vm.sp = if (has_base) pairs_start - 1 else pairs_start;
    vm.push(PyVal.fromObj(&cls.header));
    return dispatchNext(vm, frame, pc + 1);
}

fn opSetupExcept(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    if (frame.handler_depth < MAX_HANDLERS) {
        frame.handlers[frame.handler_depth] = .{
            .handler_pc = frame.code.code[pc].arg,
            .stack_sp = vm.sp,
        };
        frame.handler_depth += 1;
    }
    return dispatchNext(vm, frame, pc + 1);
}

fn opPopExcept(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    if (frame.handler_depth > 0) frame.handler_depth -= 1;
    return dispatchNext(vm, frame, pc + 1);
}

fn opRaiseExc(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    _ = frame;
    _ = pc;
    const exc = vm.pop();
    return unwindException(vm, exc);
}

fn opReturnValue(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    _ = pc;
    const ret = vm.pop();
    const res = if (frame.is_init_call) frame.init_self else ret;
    const ret_pc = frame.return_pc;
    vm.sp = frame.base_sp;
    if (vm.fp == 0) {
        vm.last_result = res;
        return vm.ops_executed;
    }
    vm.fp -= 1;
    vm.push(res);
    return dispatchNext(vm, &vm.frames[vm.fp], ret_pc);
}

fn opUnpackSequence(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    const count: usize = frame.code.code[pc].arg;
    const seq = vm.pop();
    if (seq.asObj()) |hdr| {
        if (hdr.kind == .tuple) {
            const t: *PyTuple = @fieldParentPtr("header", hdr);
            var i: usize = count;
            while (i > 0) {
                i -= 1;
                vm.push(if (i < t.len) t.items[i] else PyVal.NONE);
            }
            return dispatchNext(vm, frame, pc + 1);
        } else if (hdr.kind == .list) {
            const l: *PyList = @fieldParentPtr("header", hdr);
            var i: usize = count;
            while (i > 0) {
                i -= 1;
                vm.push(if (i < l.len) l.items[i] else PyVal.NONE);
            }
            return dispatchNext(vm, frame, pc + 1);
        }
    }
    for (0..count) |_| vm.push(PyVal.NONE);
    return dispatchNext(vm, frame, pc + 1);
}

fn opHalt(vm: *VM, frame: *Frame, pc: usize) callconv(.c) u64 {
    _ = frame;
    _ = pc;
    return vm.ops_executed;
}

/// Direct-threaded opcode dispatch table invoked via Wasm 3.0 `return_call_indirect`.
const DISPATCH: [bc.OP_COUNT]Handler = .{
    opNop,
    opLoadConst,
    opLoadFast,
    opStoreFast,
    opLoadGlobal,
    opStoreGlobal,
    opLoadAttr,
    opStoreAttr,
    opBinaryAdd,
    opBinarySub,
    opBinaryMul,
    opBinaryFloorDiv,
    opBinaryMod,
    opBinaryPow,
    opBinaryAnd,
    opBinaryOr,
    opBinaryXor,
    opBinaryLshift,
    opBinaryRshift,
    opUnaryNeg,
    opUnaryNot,
    opUnaryInvert,
    opCompare,
    opPopTop,
    opDupTop,
    opRotTwo,
    opJumpAbs,
    opPopJumpIfFalse,
    opPopJumpIfTrue,
    opJumpIfFalseOrPop,
    opJumpIfTrueOrPop,
    opGetIter,
    opForIter,
    opBuildList,
    opBuildTuple,
    opBuildMap,
    opBinarySubscr,
    opStoreSubscr,
    opSlice,
    opCallFunction,
    opCallMethod,
    opMakeFunction,
    opLoadDeref,
    opStoreDeref,
    opBuildClass,
    opSetupExcept,
    opPopExcept,
    opRaiseExc,
    opReturnValue,
    opUnpackSequence,
    opHalt,
};
