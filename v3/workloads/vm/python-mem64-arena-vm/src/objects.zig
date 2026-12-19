const std = @import("std");
const arena_mod = @import("arena.zig");
const bc = @import("bytecode.zig");

pub const Arena = arena_mod.Arena;
pub const ObjHeader = arena_mod.ObjHeader;
pub const ObjKind = arena_mod.ObjKind;
pub const PyVal = arena_mod.PyVal;

pub const PyStr = struct {
    header: ObjHeader,
    data: [*]const u8,
    len: usize,
    hash: u64,

    pub fn create(arena: *Arena, src: []const u8, hash: u64) *PyStr {
        const obj = arena.allocObj(PyStr, .str);
        const buf = arena.allocBytes(src.len);
        if (src.len > 0) @memcpy(buf, src);
        obj.data = buf.ptr;
        obj.len = src.len;
        obj.hash = hash;
        return obj;
    }

    pub inline fn bytes(self: *const PyStr) []const u8 {
        return self.data[0..self.len];
    }

    pub fn concat(arena: *Arena, a: *const PyStr, b: *const PyStr) *PyStr {
        const total = a.len + b.len;
        const buf = arena.allocBytes(total);
        if (a.len > 0) @memcpy(buf[0..a.len], a.bytes());
        if (b.len > 0) @memcpy(buf[a.len..total], b.bytes());
        const h = std.hash.Wyhash.hash(0x243f6a8885a308d3, buf);
        const obj = arena.allocObj(PyStr, .str);
        obj.data = buf.ptr;
        obj.len = total;
        obj.hash = h;
        return obj;
    }
};

pub const PyList = struct {
    header: ObjHeader,
    items: [*]PyVal,
    len: usize,
    cap: usize,

    pub fn create(arena: *Arena, initial_cap: usize) *PyList {
        const cap = if (initial_cap < 4) 4 else initial_cap;
        const obj = arena.allocObj(PyList, .list);
        const buf = arena.allocRaw(PyVal, cap);
        obj.items = buf.ptr;
        obj.len = 0;
        obj.cap = cap;
        return obj;
    }

    pub inline fn slice(self: *const PyList) []PyVal {
        return self.items[0..self.len];
    }

    pub fn append(self: *PyList, arena: *Arena, val: PyVal) void {
        if (self.len >= self.cap) {
            const new_cap = self.cap * 2;
            const new_buf = arena.allocRaw(PyVal, new_cap);
            if (self.len > 0) @memcpy(new_buf[0..self.len], self.items[0..self.len]);
            self.items = new_buf.ptr;
            self.cap = new_cap;
        }
        self.items[self.len] = val;
        self.len += 1;
    }

    pub fn pop(self: *PyList) PyVal {
        if (self.len == 0) return PyVal.NONE;
        self.len -= 1;
        return self.items[self.len];
    }

    pub fn extend(self: *PyList, arena: *Arena, vals: []const PyVal) void {
        if (self.len + vals.len > self.cap) {
            var new_cap = self.cap;
            while (new_cap < self.len + vals.len) new_cap *= 2;
            const new_buf = arena.allocRaw(PyVal, new_cap);
            if (self.len > 0) @memcpy(new_buf[0..self.len], self.items[0..self.len]);
            self.items = new_buf.ptr;
            self.cap = new_cap;
        }
        if (vals.len > 0) @memcpy(self.items[self.len .. self.len + vals.len], vals);
        self.len += vals.len;
    }

    pub fn sortAsc(self: *PyList) void {
        if (self.len <= 1) return;
        std.sort.pdq(PyVal, self.items[0..self.len], {}, pyValLessThan);
    }
};

pub const PyTuple = struct {
    header: ObjHeader,
    items: [*]PyVal,
    len: usize,

    pub fn create(arena: *Arena, vals: []const PyVal) *PyTuple {
        const obj = arena.allocObj(PyTuple, .tuple);
        const buf = arena.allocRaw(PyVal, if (vals.len == 0) 1 else vals.len);
        if (vals.len > 0) @memcpy(buf[0..vals.len], vals);
        obj.items = buf.ptr;
        obj.len = vals.len;
        return obj;
    }

    pub inline fn slice(self: *const PyTuple) []const PyVal {
        return self.items[0..self.len];
    }
};

pub const DictEntryState = enum(u8) {
    empty = 0,
    used = 1,
    dummy = 2,
};

pub const DictEntry = struct {
    state: DictEntryState = .empty,
    hash: u64 = 0,
    key: PyVal = PyVal.NONE,
    val: PyVal = PyVal.NONE,
};

/// CPython-style perturbation-probed open-addressing hash table in memory64.
pub const PyDict = struct {
    header: ObjHeader,
    entries: [*]DictEntry,
    cap: usize, // power of 2
    len: usize, // live entries
    used: usize, // live + dummy

    pub fn create(arena: *Arena, initial_cap: usize) *PyDict {
        var cap: usize = 8;
        while (cap < initial_cap) cap <<= 1;
        const obj = arena.allocObj(PyDict, .dict);
        const buf = arena.allocRaw(DictEntry, cap);
        @memset(buf, DictEntry{});
        obj.entries = buf.ptr;
        obj.cap = cap;
        obj.len = 0;
        obj.used = 0;
        return obj;
    }

    fn findSlot(self: *const PyDict, key: PyVal, h: u64) usize {
        const mask: u64 = @intCast(self.cap - 1);
        var j: u64 = h & mask;
        var perturb: u64 = h;
        var first_dummy: ?usize = null;

        while (true) {
            const idx: usize = @intCast(j & mask);
            const e = &self.entries[idx];
            switch (e.state) {
                .empty => return first_dummy orelse idx,
                .dummy => {
                    if (first_dummy == null) first_dummy = idx;
                },
                .used => {
                    if (e.hash == h and PyVal.eql(e.key, key)) {
                        return idx;
                    }
                },
            }
            perturb >>= 5;
            j = (j *% 5) +% 1 +% perturb;
        }
    }

    fn grow(self: *PyDict, arena: *Arena) void {
        const new_cap = self.cap * 2;
        const new_buf = arena.allocRaw(DictEntry, new_cap);
        @memset(new_buf, DictEntry{});
        const old_entries = self.entries[0..self.cap];
        self.entries = new_buf.ptr;
        self.cap = new_cap;
        self.used = 0;
        self.len = 0;

        for (old_entries) |e| {
            if (e.state == .used) {
                const idx = self.findSlot(e.key, e.hash);
                self.entries[idx] = e;
                self.len += 1;
                self.used += 1;
            }
        }
    }

    pub fn set(self: *PyDict, arena: *Arena, key: PyVal, val: PyVal) void {
        if ((self.used + 1) * 3 >= self.cap * 2) {
            self.grow(arena);
        }
        const h = key.hashVal();
        const idx = self.findSlot(key, h);
        const e = &self.entries[idx];
        if (e.state == .empty) {
            e.* = .{ .state = .used, .hash = h, .key = key, .val = val };
            self.len += 1;
            self.used += 1;
        } else if (e.state == .dummy) {
            e.* = .{ .state = .used, .hash = h, .key = key, .val = val };
            self.len += 1;
        } else {
            e.val = val;
        }
    }

    pub fn get(self: *const PyDict, key: PyVal) ?PyVal {
        const h = key.hashVal();
        const mask: u64 = @intCast(self.cap - 1);
        var j: u64 = h & mask;
        var perturb: u64 = h;
        while (true) {
            const idx: usize = @intCast(j & mask);
            const e = &self.entries[idx];
            switch (e.state) {
                .empty => return null,
                .dummy => {},
                .used => {
                    if (e.hash == h and PyVal.eql(e.key, key)) return e.val;
                },
            }
            perturb >>= 5;
            j = (j *% 5) +% 1 +% perturb;
        }
    }

    pub fn remove(self: *PyDict, key: PyVal) ?PyVal {
        const h = key.hashVal();
        const mask: u64 = @intCast(self.cap - 1);
        var j: u64 = h & mask;
        var perturb: u64 = h;
        while (true) {
            const idx: usize = @intCast(j & mask);
            const e = &self.entries[idx];
            switch (e.state) {
                .empty => return null,
                .dummy => {},
                .used => {
                    if (e.hash == h and PyVal.eql(e.key, key)) {
                        const old = e.val;
                        e.state = .dummy;
                        e.key = PyVal.NONE;
                        e.val = PyVal.NONE;
                        self.len -= 1;
                        return old;
                    }
                },
            }
            perturb >>= 5;
            j = (j *% 5) +% 1 +% perturb;
        }
    }
};

pub const PyRange = struct {
    header: ObjHeader,
    start: i64,
    stop: i64,
    step: i64,

    pub fn create(arena: *Arena, start: i64, stop: i64, step: i64) *PyRange {
        const obj = arena.allocObj(PyRange, .range);
        obj.start = start;
        obj.stop = stop;
        obj.step = if (step == 0) 1 else step;
        return obj;
    }

    pub fn count(self: *const PyRange) usize {
        if (self.step > 0) {
            if (self.start >= self.stop) return 0;
            const diff: u64 = @intCast(self.stop - self.start);
            const s: u64 = @intCast(self.step);
            return @intCast((diff + s - 1) / s);
        } else {
            if (self.start <= self.stop) return 0;
            const diff: u64 = @intCast(self.start - self.stop);
            const s: u64 = @intCast(-self.step);
            return @intCast((diff + s - 1) / s);
        }
    }
};

pub const IterKind = enum(u8) {
    range = 0,
    list = 1,
    tuple = 2,
    dict_keys = 3,
    str = 4,
};

pub const PyIter = struct {
    header: ObjHeader,
    kind: IterKind,
    target: *ObjHeader,
    index: usize,
    cur_val: i64,
    stop_val: i64,
    step_val: i64,

    pub fn fromVal(arena: *Arena, val: PyVal) ?*PyIter {
        const hdr = val.asObj() orelse return null;
        const it = arena.allocObj(PyIter, .iter);
        it.target = hdr;
        it.index = 0;
        it.cur_val = 0;
        it.stop_val = 0;
        it.step_val = 1;
        switch (hdr.kind) {
            .range => {
                const r: *PyRange = @fieldParentPtr("header", hdr);
                it.kind = .range;
                it.cur_val = r.start;
                it.stop_val = r.stop;
                it.step_val = r.step;
            },
            .list => it.kind = .list,
            .tuple => it.kind = .tuple,
            .dict => it.kind = .dict_keys,
            .str => it.kind = .str,
            else => return null,
        }
        return it;
    }

    pub fn next(self: *PyIter, arena: *Arena) ?PyVal {
        switch (self.kind) {
            .range => {
                if ((self.step_val > 0 and self.cur_val >= self.stop_val) or
                    (self.step_val < 0 and self.cur_val <= self.stop_val))
                {
                    return null;
                }
                const v = self.cur_val;
                self.cur_val +%= self.step_val;
                return PyVal.fromInt(v);
            },
            .list => {
                const lst: *PyList = @fieldParentPtr("header", self.target);
                if (self.index >= lst.len) return null;
                const v = lst.items[self.index];
                self.index += 1;
                return v;
            },
            .tuple => {
                const tup: *PyTuple = @fieldParentPtr("header", self.target);
                if (self.index >= tup.len) return null;
                const v = tup.items[self.index];
                self.index += 1;
                return v;
            },
            .dict_keys => {
                const d: *PyDict = @fieldParentPtr("header", self.target);
                while (self.index < d.cap) {
                    const e = &d.entries[self.index];
                    self.index += 1;
                    if (e.state == .used) return e.key;
                }
                return null;
            },
            .str => {
                const s: *PyStr = @fieldParentPtr("header", self.target);
                if (self.index >= s.len) return null;
                const ch = arena.internString(s.data[self.index .. self.index + 1]);
                self.index += 1;
                return PyVal.fromObj(&ch.header);
            },
        }
    }
};

pub const PyCode = struct {
    header: ObjHeader,
    name: *PyStr,
    code: [*]const bc.Instr,
    code_len: usize,
    consts: [*]const PyVal,
    consts_len: usize,
    names: [*]const *PyStr,
    names_len: usize,
    num_locals: u16,
    num_args: u16,
    num_free: u16,
    num_cells: u16,
};

pub const PyCell = struct {
    header: ObjHeader,
    val: PyVal,

    pub fn create(arena: *Arena, v: PyVal) *PyCell {
        const obj = arena.allocObj(PyCell, .cell);
        obj.val = v;
        return obj;
    }
};

pub const PyFunction = struct {
    header: ObjHeader,
    code: *PyCode,
    closure: [*]*PyCell,
    closure_len: usize,

    pub fn create(arena: *Arena, code: *PyCode, cells: []const *PyCell) *PyFunction {
        const obj = arena.allocObj(PyFunction, .func);
        obj.code = code;
        const buf = arena.allocRaw(*PyCell, if (cells.len == 0) 1 else cells.len);
        if (cells.len > 0) @memcpy(buf[0..cells.len], cells);
        obj.closure = buf.ptr;
        obj.closure_len = cells.len;
        return obj;
    }
};

pub const PyClass = struct {
    header: ObjHeader,
    name: *PyStr,
    base: ?*PyClass,
    methods: *PyDict,

    pub fn create(arena: *Arena, name: *PyStr, base: ?*PyClass) *PyClass {
        const obj = arena.allocObj(PyClass, .class);
        obj.name = name;
        obj.base = base;
        obj.methods = PyDict.create(arena, 8);
        return obj;
    }

    pub fn lookupMethod(self: *const PyClass, attr: *PyStr) ?PyVal {
        var cur: ?*const PyClass = self;
        while (cur) |cls| {
            if (cls.methods.get(PyVal.fromObj(&attr.header))) |m| return m;
            cur = cls.base;
        }
        return null;
    }
};

pub const PyInstance = struct {
    header: ObjHeader,
    class: *PyClass,
    attrs: *PyDict,

    pub fn create(arena: *Arena, cls: *PyClass) *PyInstance {
        const obj = arena.allocObj(PyInstance, .instance);
        obj.class = cls;
        obj.attrs = PyDict.create(arena, 8);
        return obj;
    }
};

pub const PyBoundMethod = struct {
    header: ObjHeader,
    self_val: PyVal,
    func: *PyFunction,

    pub fn create(arena: *Arena, self_val: PyVal, func: *PyFunction) *PyBoundMethod {
        const obj = arena.allocObj(PyBoundMethod, .bound_method);
        obj.self_val = self_val;
        obj.func = func;
        return obj;
    }
};

pub fn objTruthy(h: *ObjHeader) bool {
    return switch (h.kind) {
        .str => (@as(*PyStr, @fieldParentPtr("header", h))).len != 0,
        .list => (@as(*PyList, @fieldParentPtr("header", h))).len != 0,
        .tuple => (@as(*PyTuple, @fieldParentPtr("header", h))).len != 0,
        .dict => (@as(*PyDict, @fieldParentPtr("header", h))).len != 0,
        .range => (@as(*PyRange, @fieldParentPtr("header", h))).count() != 0,
        else => true,
    };
}

pub fn objHash(h: *ObjHeader) u64 {
    return switch (h.kind) {
        .str => (@as(*PyStr, @fieldParentPtr("header", h))).hash,
        .tuple => blk: {
            const t: *PyTuple = @fieldParentPtr("header", h);
            var acc: u64 = 0x345678 ^ @as(u64, t.len);
            for (t.slice()) |item| {
                acc = (acc *% 1000003) ^ item.hashVal();
            }
            break :blk arena_mod.splitmix64(acc);
        },
        else => arena_mod.splitmix64(@as(u64, h.id)),
    };
}

pub fn objEqual(a: *ObjHeader, b: *ObjHeader) bool {
    if (a == b) return true;
    if (a.kind != b.kind) return false;
    return switch (a.kind) {
        .str => blk: {
            const sa: *PyStr = @fieldParentPtr("header", a);
            const sb: *PyStr = @fieldParentPtr("header", b);
            break :blk sa.hash == sb.hash and std.mem.eql(u8, sa.bytes(), sb.bytes());
        },
        .tuple => blk: {
            const ta: *PyTuple = @fieldParentPtr("header", a);
            const tb: *PyTuple = @fieldParentPtr("header", b);
            if (ta.len != tb.len) break :blk false;
            for (ta.slice(), tb.slice()) |xa, xb| {
                if (!PyVal.eql(xa, xb)) break :blk false;
            }
            break :blk true;
        },
        .list => blk: {
            const la: *PyList = @fieldParentPtr("header", a);
            const lb: *PyList = @fieldParentPtr("header", b);
            if (la.len != lb.len) break :blk false;
            for (la.slice(), lb.slice()) |xa, xb| {
                if (!PyVal.eql(xa, xb)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

pub fn pyValCompare(a: PyVal, b: PyVal) i32 {
    if ((a.tag == .int or a.tag == .bool_val) and (b.tag == .int or b.tag == .bool_val)) {
        const ia = a.asInt();
        const ib = b.asInt();
        if (ia < ib) return -1;
        if (ia > ib) return 1;
        return 0;
    }
    if (a.tag == .obj and b.tag == .obj) {
        const ha = a.asObj().?;
        const hb = b.asObj().?;
        if (ha.kind == .str and hb.kind == .str) {
            const sa: *PyStr = @fieldParentPtr("header", ha);
            const sb: *PyStr = @fieldParentPtr("header", hb);
            return switch (std.mem.order(u8, sa.bytes(), sb.bytes())) {
                .lt => -1,
                .eq => 0,
                .gt => 1,
            };
        }
        if (ha.kind == .tuple and hb.kind == .tuple) {
            const ta: *PyTuple = @fieldParentPtr("header", ha);
            const tb: *PyTuple = @fieldParentPtr("header", hb);
            const n = @min(ta.len, tb.len);
            for (0..n) |i| {
                const c = pyValCompare(ta.items[i], tb.items[i]);
                if (c != 0) return c;
            }
            if (ta.len < tb.len) return -1;
            if (ta.len > tb.len) return 1;
            return 0;
        }
        if (ha.kind == .list and hb.kind == .list) {
            const la: *PyList = @fieldParentPtr("header", ha);
            const lb: *PyList = @fieldParentPtr("header", hb);
            const n = @min(la.len, lb.len);
            for (0..n) |i| {
                const c = pyValCompare(la.items[i], lb.items[i]);
                if (c != 0) return c;
            }
            if (la.len < lb.len) return -1;
            if (la.len > lb.len) return 1;
            return 0;
        }
    }
    return 0;
}

pub fn pyValLessThan(_: void, a: PyVal, b: PyVal) bool {
    return pyValCompare(a, b) < 0;
}

pub fn markVal(val: PyVal) void {
    const hdr = val.asObj() orelse return;
    markObj(hdr);
}

pub fn markObj(hdr: *ObjHeader) void {
    if (hdr.marked) return;
    hdr.marked = true;
    switch (hdr.kind) {
        .str, .range => {},
        .list => {
            const l: *PyList = @fieldParentPtr("header", hdr);
            for (l.slice()) |v| markVal(v);
        },
        .tuple => {
            const t: *PyTuple = @fieldParentPtr("header", hdr);
            for (t.slice()) |v| markVal(v);
        },
        .dict => {
            const d: *PyDict = @fieldParentPtr("header", hdr);
            for (d.entries[0..d.cap]) |e| {
                if (e.state == .used) {
                    markVal(e.key);
                    markVal(e.val);
                }
            }
        },
        .iter => {
            const it: *PyIter = @fieldParentPtr("header", hdr);
            markObj(it.target);
        },
        .code => {
            const c: *PyCode = @fieldParentPtr("header", hdr);
            markObj(&c.name.header);
            for (c.consts[0..c.consts_len]) |v| markVal(v);
            for (c.names[0..c.names_len]) |nm| markObj(&nm.header);
        },
        .func => {
            const f: *PyFunction = @fieldParentPtr("header", hdr);
            markObj(&f.code.header);
            for (f.closure[0..f.closure_len]) |cell| markObj(&cell.header);
        },
        .cell => {
            const cell: *PyCell = @fieldParentPtr("header", hdr);
            markVal(cell.val);
        },
        .class => {
            const cls: *PyClass = @fieldParentPtr("header", hdr);
            markObj(&cls.name.header);
            if (cls.base) |b| markObj(&b.header);
            markObj(&cls.methods.header);
        },
        .instance => {
            const inst: *PyInstance = @fieldParentPtr("header", hdr);
            markObj(&inst.class.header);
            markObj(&inst.attrs.header);
        },
        .bound_method => {
            const bm: *PyBoundMethod = @fieldParentPtr("header", hdr);
            markVal(bm.self_val);
            markObj(&bm.func.header);
        },
    }
}
