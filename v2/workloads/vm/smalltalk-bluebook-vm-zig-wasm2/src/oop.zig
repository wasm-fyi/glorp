const std = @import("std");

pub const Oop = u32;

pub const MAX_OBJS = 8192;
pub const HEAP_WORDS = 96 * 1024;

pub const NIL_OOP: Oop = 0;
pub const FALSE_OOP: Oop = 2;
pub const TRUE_OOP: Oop = 4;

pub fn isInt(oop: Oop) bool {
    return (oop & 1) != 0;
}

pub fn intOop(v: i32) Oop {
    return @bitCast((v << 1) | 1);
}

pub fn oopInt(oop: Oop) i32 {
    const s: i32 = @bitCast(oop);
    return s >> 1;
}

pub fn otIndex(oop: Oop) usize {
    return @intCast(oop >> 1);
}

pub fn indexToOop(idx: usize) Oop {
    return @intCast(idx << 1);
}

pub const OTEntry = struct {
    class_oop: Oop = NIL_OOP,
    body_off: u32 = 0,
    word_len: u16 = 0,
    byte_len: u16 = 0,
    is_bytes: bool = false,
    alive: bool = false,
    marked: bool = false,
    pinned: bool = false,
    next_free: u32 = 0,
};

pub const ObjectMemory = struct {
    ot: [MAX_OBJS]OTEntry = undefined,
    words: [HEAP_WORDS]u32 = undefined,
    free_head: u32 = 0,
    word_top: u32 = 0,
    live_objs: u32 = 0,
    total_allocs: u64 = 0,
    total_freed: u64 = 0,
    gc_runs: u64 = 0,

    // Well-known class oops set by bootstrap
    cls_small_int: Oop = NIL_OOP,

    pub fn init(self: *ObjectMemory) void {
        self.word_top = 0;
        self.live_objs = 0;
        self.total_allocs = 0;
        self.total_freed = 0;
        self.gc_runs = 0;
        self.cls_small_int = NIL_OOP;

        // Reserve indices 0..MAX_OBJS-1; 0=nil, 1=false, 2=true pinned at bootstrap
        for (0..MAX_OBJS) |i| {
            self.ot[i] = .{
                .alive = false,
                .next_free = if (i + 1 < MAX_OBJS) @intCast(i + 1) else 0,
            };
        }
        self.free_head = 1;
    }

    pub fn allocWords(self: *ObjectMemory, class_oop: Oop, nwords: u16, pinned: bool) !Oop {
        if (self.free_head == 0) return error.OutOfObjectTable;
        if (self.word_top + nwords > HEAP_WORDS) return error.OutOfHeapWords;

        const idx: usize = @intCast(self.free_head);
        self.free_head = self.ot[idx].next_free;
        const off = self.word_top;
        self.word_top += nwords;

        for (0..nwords) |k| {
            self.words[off + k] = NIL_OOP;
        }
        self.ot[idx] = .{
            .class_oop = class_oop,
            .body_off = off,
            .word_len = nwords,
            .byte_len = 0,
            .is_bytes = false,
            .alive = true,
            .marked = false,
            .pinned = pinned,
            .next_free = 0,
        };
        self.live_objs += 1;
        self.total_allocs += 1;
        return indexToOop(idx);
    }

    pub fn allocFixedAt(self: *ObjectMemory, idx: usize, class_oop: Oop, nwords: u16) !Oop {
        // Used only during early bootstrap for nil/false/true at indices 0, 1, 2
        if (self.word_top + nwords > HEAP_WORDS) return error.OutOfHeapWords;
        // Remove idx from free_head chain if present
        if (self.free_head == idx) {
            self.free_head = self.ot[idx].next_free;
        } else if (idx > 0) {
            var cur = self.free_head;
            while (cur != 0) {
                if (self.ot[cur].next_free == idx) {
                    self.ot[cur].next_free = self.ot[idx].next_free;
                    break;
                }
                cur = self.ot[cur].next_free;
            }
        }
        const off = self.word_top;
        self.word_top += nwords;
        for (0..nwords) |k| self.words[off + k] = NIL_OOP;
        self.ot[idx] = .{
            .class_oop = class_oop,
            .body_off = off,
            .word_len = nwords,
            .is_bytes = false,
            .alive = true,
            .marked = false,
            .pinned = true,
            .next_free = 0,
        };
        self.live_objs += 1;
        self.total_allocs += 1;
        return indexToOop(idx);
    }

    pub fn allocBytes(self: *ObjectMemory, class_oop: Oop, bytes: []const u8, pinned: bool) !Oop {
        const nwords: u16 = @intCast((bytes.len + 3) / 4);
        if (self.free_head == 0) return error.OutOfObjectTable;
        if (self.word_top + nwords > HEAP_WORDS) return error.OutOfHeapWords;

        const idx: usize = @intCast(self.free_head);
        self.free_head = self.ot[idx].next_free;
        const off = self.word_top;
        self.word_top += nwords;

        for (0..nwords) |k| self.words[off + k] = 0;
        for (bytes, 0..) |b, bi| {
            const wi = off + @as(u32, @intCast(bi >> 2));
            const sh: u5 = @intCast((bi & 3) * 8);
            self.words[wi] |= @as(u32, b) << sh;
        }
        self.ot[idx] = .{
            .class_oop = class_oop,
            .body_off = off,
            .word_len = nwords,
            .byte_len = @intCast(bytes.len),
            .is_bytes = true,
            .alive = true,
            .marked = false,
            .pinned = pinned,
            .next_free = 0,
        };
        self.live_objs += 1;
        self.total_allocs += 1;
        return indexToOop(idx);
    }

    pub fn classOf(self: *const ObjectMemory, oop: Oop) Oop {
        if (isInt(oop)) return self.cls_small_int;
        const idx = otIndex(oop);
        if (idx >= MAX_OBJS or !self.ot[idx].alive) return NIL_OOP;
        return self.ot[idx].class_oop;
    }

    pub fn setClass(self: *ObjectMemory, oop: Oop, cls: Oop) void {
        if (isInt(oop)) return;
        const idx = otIndex(oop);
        if (idx < MAX_OBJS) self.ot[idx].class_oop = cls;
    }

    pub fn wordLen(self: *const ObjectMemory, oop: Oop) u16 {
        if (isInt(oop)) return 0;
        return self.ot[otIndex(oop)].word_len;
    }

    pub fn byteLen(self: *const ObjectMemory, oop: Oop) u16 {
        if (isInt(oop)) return 0;
        return self.ot[otIndex(oop)].byte_len;
    }

    pub fn fetchPointer(self: *const ObjectMemory, oop: Oop, field: usize) Oop {
        const e = &self.ot[otIndex(oop)];
        if (field >= e.word_len) return NIL_OOP;
        return self.words[e.body_off + field];
    }

    pub fn storePointer(self: *ObjectMemory, oop: Oop, field: usize, val: Oop) void {
        const e = &self.ot[otIndex(oop)];
        if (field < e.word_len) {
            self.words[e.body_off + field] = val;
        }
    }

    pub fn fetchByte(self: *const ObjectMemory, oop: Oop, bi: usize) u8 {
        const e = &self.ot[otIndex(oop)];
        if (bi >= e.byte_len) return 0;
        const w = self.words[e.body_off + (bi >> 2)];
        const sh: u5 = @intCast((bi & 3) * 8);
        return @truncate(w >> sh);
    }

    pub fn bytesEqual(self: *const ObjectMemory, a: Oop, b: []const u8) bool {
        const e = &self.ot[otIndex(a)];
        if (!e.is_bytes or e.byte_len != b.len) return false;
        for (b, 0..) |ch, i| {
            if (self.fetchByte(a, i) != ch) return false;
        }
        return true;
    }

    pub fn markFrom(self: *ObjectMemory, roots: []const Oop) void {
        var stack: [2048]Oop = undefined;
        var sp: usize = 0;
        for (roots) |r| {
            if (!isInt(r) and sp < 2048) {
                stack[sp] = r;
                sp += 1;
            }
        }
        while (sp > 0) {
            sp -= 1;
            const oop = stack[sp];
            if (isInt(oop)) continue;
            const idx = otIndex(oop);
            if (idx >= MAX_OBJS) continue;
            const e = &self.ot[idx];
            if (!e.alive or e.marked) continue;
            e.marked = true;

            if (!isInt(e.class_oop) and sp < 2047) {
                stack[sp] = e.class_oop;
                sp += 1;
            }
            if (!e.is_bytes) {
                for (0..e.word_len) |f| {
                    const child = self.words[e.body_off + f];
                    if (!isInt(child) and sp < 2048) {
                        stack[sp] = child;
                        sp += 1;
                    }
                }
            }
        }
    }

    pub fn collectGarbage(self: *ObjectMemory, roots: []const Oop) void {
        self.gc_runs += 1;
        self.markFrom(roots);

        for (0..MAX_OBJS) |i| {
            const e = &self.ot[i];
            if (!e.alive) continue;
            if (e.marked or e.pinned) {
                e.marked = false;
            } else {
                e.alive = false;
                e.next_free = self.free_head;
                self.free_head = @intCast(i);
                self.live_objs -= 1;
                self.total_freed += 1;
            }
        }

        // Object-Table sliding compaction: copy live bodies into fresh scratch order
        // Since ot entries are allocated in monotonically increasing body_off since last compaction,
        // wait: recycled OT slots can have out-of-order body_off! So sort live indices by body_off or compact via scratch buffer:
        var live_idxs: [MAX_OBJS]u16 = undefined;
        var live_cnt: usize = 0;
        for (0..MAX_OBJS) |i| {
            if (self.ot[i].alive and self.ot[i].word_len > 0) {
                live_idxs[live_cnt] = @intCast(i);
                live_cnt += 1;
            }
        }
        // Insertion sort by body_off (almost sorted already!)
        for (1..live_cnt) |i| {
            const key = live_idxs[i];
            const key_off = self.ot[key].body_off;
            var j = i;
            while (j > 0 and self.ot[live_idxs[j - 1]].body_off > key_off) {
                live_idxs[j] = live_idxs[j - 1];
                j -= 1;
            }
            live_idxs[j] = key;
        }
        var new_top: u32 = 0;
        for (0..live_cnt) |i| {
            const idx = live_idxs[i];
            const old_off = self.ot[idx].body_off;
            const len = self.ot[idx].word_len;
            if (old_off != new_top) {
                for (0..len) |w| {
                    self.words[new_top + w] = self.words[old_off + w];
                }
                self.ot[idx].body_off = new_top;
            }
            new_top += len;
        }
        self.word_top = new_top;
    }
};
