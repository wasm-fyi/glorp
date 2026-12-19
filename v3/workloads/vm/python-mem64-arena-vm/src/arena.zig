const std = @import("std");

/// 64-bit addressable memory64 object arena for the Python bytecode VM.
/// In wasm64, `usize` and all pointers are natively 64-bit, enabling >4GB
/// object arenas without 32-bit pointer truncation.
pub const ARENA_CAPACITY: usize = 6 * 1024 * 1024; // 6 MiB static backing pool, reset per benchmark()

pub const ObjKind = enum(u8) {
    str = 1,
    list = 2,
    tuple = 3,
    dict = 4,
    range = 5,
    iter = 6,
    code = 7,
    func = 8,
    cell = 9,
    class = 10,
    instance = 11,
    bound_method = 12,
};

pub const ObjHeader = struct {
    kind: ObjKind,
    marked: bool = false,
    _pad: u16 = 0,
    id: u32 = 0,
    next: ?*ObjHeader = null,
};

pub const ValTag = enum(u8) {
    none = 0,
    bool_val = 1,
    int = 2,
    obj = 3,
    builtin = 4,
};

/// 64-bit tagged Python runtime value (supports full 64-bit signed ints and
/// full 64-bit memory64 object pointers).
pub const PyVal = struct {
    tag: ValTag,
    payload: u64,

    pub const NONE: PyVal = .{ .tag = .none, .payload = 0 };
    pub const TRUE: PyVal = .{ .tag = .bool_val, .payload = 1 };
    pub const FALSE: PyVal = .{ .tag = .bool_val, .payload = 0 };

    pub inline fn fromInt(v: i64) PyVal {
        return .{ .tag = .int, .payload = @bitCast(v) };
    }

    pub inline fn fromBool(b: bool) PyVal {
        return if (b) TRUE else FALSE;
    }

    pub inline fn fromObj(ptr: *ObjHeader) PyVal {
        return .{ .tag = .obj, .payload = @intFromPtr(ptr) };
    }

    pub inline fn fromBuiltin(id: u64) PyVal {
        return .{ .tag = .builtin, .payload = id };
    }

    pub inline fn asInt(self: PyVal) i64 {
        return switch (self.tag) {
            .int => @bitCast(self.payload),
            .bool_val => @intCast(self.payload),
            else => 0,
        };
    }

    pub inline fn asObj(self: PyVal) ?*ObjHeader {
        if (self.tag != .obj or self.payload == 0) return null;
        return @ptrFromInt(@as(usize, @intCast(self.payload)));
    }

    pub inline fn isTruthy(self: PyVal) bool {
        return switch (self.tag) {
            .none => false,
            .bool_val => self.payload != 0,
            .int => self.payload != 0,
            .builtin => true,
            .obj => objTruthy(self.asObj().?),
        };
    }

    pub fn hashVal(self: PyVal) u64 {
        return switch (self.tag) {
            .none => 0x9e3779b97f4a7c15,
            .bool_val => self.payload *% 0xbf58476d1ce4e5b9 +% 1,
            .int => splitmix64(self.payload),
            .builtin => splitmix64(self.payload ^ 0x517cc1b727220a95),
            .obj => objHash(self.asObj().?),
        };
    }

    pub fn eql(a: PyVal, b: PyVal) bool {
        if (a.tag == b.tag) {
            return switch (a.tag) {
                .none => true,
                .bool_val, .int, .builtin => a.payload == b.payload,
                .obj => objEqual(a.asObj().?, b.asObj().?),
            };
        }
        // Python: True == 1, False == 0
        if ((a.tag == .bool_val and b.tag == .int) or (a.tag == .int and b.tag == .bool_val)) {
            return a.asInt() == b.asInt();
        }
        return false;
    }
};

pub inline fn splitmix64(x_in: u64) u64 {
    var x = x_in +% 0x9e3779b97f4a7c15;
    x = (x ^ (x >> 30)) *% 0xbf58476d1ce4e5b9;
    x = (x ^ (x >> 27)) *% 0x94d049bb133111eb;
    return x ^ (x >> 31);
}

// Forwarded hooks implemented in objects.zig
const objects = @import("objects.zig");
fn objTruthy(h: *ObjHeader) bool {
    return objects.objTruthy(h);
}
fn objHash(h: *ObjHeader) u64 {
    return objects.objHash(h);
}
fn objEqual(a: *ObjHeader, b: *ObjHeader) bool {
    return objects.objEqual(a, b);
}

/// Backing static 64-bit linear-memory storage for the arena.
var backing_memory: [ARENA_CAPACITY]u8 align(16) = undefined;

/// 64-bit bump + bulk-memory arena with tracked GC object list and string intern table.
pub const Arena = struct {
    offset: usize = 0,
    peak_offset: usize = 0,
    total_allocs: u64 = 0,
    total_bytes: u64 = 0,
    gc_runs: u64 = 0,
    live_objects: u64 = 0,
    next_id: u32 = 1,
    head: ?*ObjHeader = null,
    intern_slots: [INTERN_CAP]?*objects.PyStr = @splat(null),

    const INTERN_CAP: usize = 1024;

    pub fn reset(self: *Arena) void {
        self.offset = 0;
        self.peak_offset = 0;
        self.total_allocs = 0;
        self.total_bytes = 0;
        self.gc_runs = 0;
        self.live_objects = 0;
        self.next_id = 1;
        self.head = null;
        @memset(&self.intern_slots, null);
    }

    pub fn allocRaw(self: *Arena, comptime T: type, count: usize) []T {
        const align_val = @alignOf(T);
        const aligned = (self.offset + align_val - 1) & ~(@as(usize, align_val - 1));
        const byte_len = count * @sizeOf(T);
        const end = aligned + byte_len;
        if (end > ARENA_CAPACITY) {
            // Arena full: should not happen in benchmark bounds
            @trap();
        }
        self.offset = end;
        if (end > self.peak_offset) self.peak_offset = end;
        self.total_allocs +%= 1;
        self.total_bytes +%= @as(u64, byte_len);
        const ptr: [*]T = @ptrCast(@alignCast(&backing_memory[aligned]));
        return ptr[0..count];
    }

    pub fn allocBytes(self: *Arena, len: usize) []u8 {
        return self.allocRaw(u8, len);
    }

    pub fn allocObj(self: *Arena, comptime T: type, kind: ObjKind) *T {
        const slice = self.allocRaw(T, 1);
        const obj = &slice[0];
        obj.header = .{
            .kind = kind,
            .marked = false,
            .id = self.next_id,
            .next = self.head,
        };
        self.next_id +%= 1;
        self.head = &obj.header;
        self.live_objects +%= 1;
        return obj;
    }

    pub fn internString(self: *Arena, bytes: []const u8) *objects.PyStr {
        const h = std.hash.Wyhash.hash(0x243f6a8885a308d3, bytes);
        const mask = INTERN_CAP - 1;
        var idx: usize = @intCast(h & mask);
        var probes: usize = 0;
        while (probes < INTERN_CAP) : (probes += 1) {
            if (self.intern_slots[idx]) |existing| {
                if (existing.hash == h and std.mem.eql(u8, existing.bytes(), bytes)) {
                    return existing;
                }
            } else {
                const s = objects.PyStr.create(self, bytes, h);
                self.intern_slots[idx] = s;
                return s;
            }
            idx = (idx + 1) & mask;
        }
        return objects.PyStr.create(self, bytes, h);
    }

    /// Mark-and-sweep reachability pass over the 64-bit object graph.
    /// Reclaims unreachable nodes from the tracked object list and records GC telemetry.
    pub fn sweepUnmarked(self: *Arena) u64 {
        self.gc_runs +%= 1;
        var reclaimed: u64 = 0;
        var prev: ?*ObjHeader = null;
        var cur = self.head;
        while (cur) |node| {
            const nxt = node.next;
            if (node.marked) {
                node.marked = false;
                prev = node;
            } else {
                if (prev) |p| {
                    p.next = nxt;
                } else {
                    self.head = nxt;
                }
                reclaimed +%= 1;
                if (self.live_objects > 0) self.live_objects -= 1;
            }
            cur = nxt;
        }
        return reclaimed;
    }

    pub fn markInterns(self: *Arena) void {
        for (self.intern_slots) |slot| {
            if (slot) |s| {
                s.header.marked = true;
            }
        }
    }
};
