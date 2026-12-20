const std = @import("std");

pub const QueueKind = enum(u8) {
    none = 0,
    small = 1,
    main = 2,
};

pub const Entry = struct {
    key: u64,
    val: u64,
    freq: u2,
    queue: QueueKind,
    in_use: bool,
};

const TableSlot = struct {
    key: u64,
    val_idx: i32, // >=0 index, -1 empty, -2 tombstone
};

const FifoRing = struct {
    buf: []u32,
    head: usize,
    tail: usize,
    len: usize,
    cap: usize,

    fn init(alloc: std.mem.Allocator, cap: usize) !FifoRing {
        const buf = try alloc.alloc(u32, cap);
        return FifoRing{
            .buf = buf,
            .head = 0,
            .tail = 0,
            .len = 0,
            .cap = cap,
        };
    }

    fn pushBack(self: *FifoRing, idx: u32) void {
        self.buf[self.tail] = idx;
        self.tail = (self.tail + 1) % self.cap;
        self.len += 1;
    }

    fn popFront(self: *FifoRing) u32 {
        const v = self.buf[self.head];
        self.head = (self.head + 1) % self.cap;
        self.len -= 1;
        return v;
    }
};

const GhostRing = struct {
    ring: []u64,
    head: usize,
    tail: usize,
    len: usize,
    cap: usize,
    slots: []TableSlot,
    mask: usize,
    tombstones: usize,

    fn init(alloc: std.mem.Allocator, cap: usize) !GhostRing {
        var pow2: usize = 16;
        while (pow2 < cap * 2) pow2 *= 2;
        const ring = try alloc.alloc(u64, cap);
        const slots = try alloc.alloc(TableSlot, pow2);
        for (slots) |*s| {
            s.* = .{ .key = 0, .val_idx = -1 };
        }
        return GhostRing{
            .ring = ring,
            .head = 0,
            .tail = 0,
            .len = 0,
            .cap = cap,
            .slots = slots,
            .mask = pow2 - 1,
            .tombstones = 0,
        };
    }

    fn hashKey(key: u64) usize {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, key, .little);
        return @truncate(std.hash.Wyhash.hash(0x9E3779B97F4A7C15, &buf));
    }

    fn rehash(self: *GhostRing) void {
        for (self.slots) |*s| {
            s.* = .{ .key = 0, .val_idx = -1 };
        }
        self.tombstones = 0;
        var i: usize = 0;
        while (i < self.len) : (i += 1) {
            const pos = (self.head + i) % self.cap;
            const k = self.ring[pos];
            self.putSlot(k, @intCast(pos));
        }
    }

    fn findSlot(self: *const GhostRing, key: u64) ?usize {
        var idx = hashKey(key) & self.mask;
        var probe: usize = 0;
        while (probe < self.slots.len) : (probe += 1) {
            const s = self.slots[idx];
            if (s.val_idx == -1) return null;
            if (s.val_idx >= 0 and s.key == key) return idx;
            idx = (idx + 1) & self.mask;
        }
        return null;
    }

    fn putSlot(self: *GhostRing, key: u64, ring_pos: i32) void {
        if (self.tombstones > self.slots.len / 4) {
            self.rehash();
        }
        var idx = hashKey(key) & self.mask;
        var first_tomb: ?usize = null;
        var probe: usize = 0;
        while (probe < self.slots.len) : (probe += 1) {
            const s = self.slots[idx];
            if (s.val_idx == -1) {
                const target = if (first_tomb) |t| blk: {
                    self.tombstones -= 1;
                    break :blk t;
                } else idx;
                self.slots[target] = .{ .key = key, .val_idx = ring_pos };
                return;
            }
            if (s.val_idx == -2 and first_tomb == null) {
                first_tomb = idx;
            } else if (s.val_idx >= 0 and s.key == key) {
                self.slots[idx].val_idx = ring_pos;
                return;
            }
            idx = (idx + 1) & self.mask;
        }
    }

    fn containsAndRemove(self: *GhostRing, key: u64) bool {
        const slot_idx = self.findSlot(key) orelse return false;
        self.slots[slot_idx].val_idx = -2;
        self.tombstones += 1;
        return true;
    }

    fn push(self: *GhostRing, key: u64) void {
        if (self.cap == 0) return;
        if (self.findSlot(key) != null) return;
        if (self.len == self.cap) {
            const old_key = self.ring[self.head];
            if (self.findSlot(old_key)) |s_idx| {
                // Only remove if that slot still points to head
                if (self.slots[s_idx].val_idx == @as(i32, @intCast(self.head))) {
                    self.slots[s_idx].val_idx = -2;
                    self.tombstones += 1;
                }
            }
            self.head = (self.head + 1) % self.cap;
            self.len -= 1;
        }
        const pos = self.tail;
        self.ring[pos] = key;
        self.tail = (self.tail + 1) % self.cap;
        self.len += 1;
        self.putSlot(key, @intCast(pos));
    }
};

pub const S3FifoCache = struct {
    entries: []Entry,
    free_stack: []u32,
    free_top: usize,
    table: []TableSlot,
    table_mask: usize,
    tombstones: usize,
    small: FifoRing,
    main: FifoRing,
    ghost: GhostRing,
    cap_small: usize,
    cap_main: usize,
    hits_count: u32,
    misses_count: u32,
    promotions_to_main: u32,
    ghost_rescues: u32,
    small_evictions: u32,
    main_evictions: u32,
    main_second_chances: u32,

    pub fn init(alloc: std.mem.Allocator, total_cap: usize) !S3FifoCache {
        const cap_small = @max(@as(usize, 2), total_cap / 10);
        const cap_main = total_cap - cap_small;
        const pool_cap = total_cap + 2;

        var pow2: usize = 16;
        while (pow2 < pool_cap * 2) pow2 *= 2;

        const entries = try alloc.alloc(Entry, pool_cap);
        const free_stack = try alloc.alloc(u32, pool_cap);
        for (entries, 0..) |*e, i| {
            e.* = .{ .key = 0, .val = 0, .freq = 0, .queue = .none, .in_use = false };
            free_stack[i] = @intCast(pool_cap - 1 - i);
        }

        const table = try alloc.alloc(TableSlot, pow2);
        for (table) |*s| {
            s.* = .{ .key = 0, .val_idx = -1 };
        }

        return S3FifoCache{
            .entries = entries,
            .free_stack = free_stack,
            .free_top = pool_cap,
            .table = table,
            .table_mask = pow2 - 1,
            .tombstones = 0,
            .small = try FifoRing.init(alloc, cap_small + 2),
            .main = try FifoRing.init(alloc, cap_main + 2),
            .ghost = try GhostRing.init(alloc, cap_main),
            .cap_small = cap_small,
            .cap_main = cap_main,
            .hits_count = 0,
            .misses_count = 0,
            .promotions_to_main = 0,
            .ghost_rescues = 0,
            .small_evictions = 0,
            .main_evictions = 0,
            .main_second_chances = 0,
        };
    }

    fn hashKey(key: u64) usize {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, key, .little);
        return @truncate(std.hash.Wyhash.hash(0x517CC1B727220A95, &buf));
    }

    fn rehashTable(self: *S3FifoCache) void {
        for (self.table) |*s| {
            s.* = .{ .key = 0, .val_idx = -1 };
        }
        self.tombstones = 0;
        for (self.entries, 0..) |e, idx| {
            if (e.in_use) {
                self.insertSlot(e.key, @intCast(idx));
            }
        }
    }

    fn findSlot(self: *const S3FifoCache, key: u64) ?usize {
        var idx = hashKey(key) & self.table_mask;
        var probe: usize = 0;
        while (probe < self.table.len) : (probe += 1) {
            const s = self.table[idx];
            if (s.val_idx == -1) return null;
            if (s.val_idx >= 0 and s.key == key) return idx;
            idx = (idx + 1) & self.table_mask;
        }
        return null;
    }

    fn insertSlot(self: *S3FifoCache, key: u64, entry_idx: i32) void {
        if (self.tombstones > self.table.len / 4) {
            self.rehashTable();
        }
        var idx = hashKey(key) & self.table_mask;
        var first_tomb: ?usize = null;
        var probe: usize = 0;
        while (probe < self.table.len) : (probe += 1) {
            const s = self.table[idx];
            if (s.val_idx == -1) {
                const target = if (first_tomb) |t| blk: {
                    self.tombstones -= 1;
                    break :blk t;
                } else idx;
                self.table[target] = .{ .key = key, .val_idx = entry_idx };
                return;
            }
            if (s.val_idx == -2 and first_tomb == null) {
                first_tomb = idx;
            } else if (s.val_idx >= 0 and s.key == key) {
                self.table[idx].val_idx = entry_idx;
                return;
            }
            idx = (idx + 1) & self.table_mask;
        }
    }

    fn removeSlot(self: *S3FifoCache, key: u64) void {
        if (self.findSlot(key)) |idx| {
            self.table[idx].val_idx = -2;
            self.tombstones += 1;
        }
    }

    fn allocEntry(self: *S3FifoCache) u32 {
        self.free_top -= 1;
        return self.free_stack[self.free_top];
    }

    fn freeEntry(self: *S3FifoCache, idx: u32) void {
        self.entries[idx].in_use = false;
        self.entries[idx].queue = .none;
        self.free_stack[self.free_top] = idx;
        self.free_top += 1;
    }

    fn evictMain(self: *S3FifoCache) void {
        while (self.main.len > 0) {
            const idx = self.main.popFront();
            if (self.entries[idx].freq > 0) {
                self.entries[idx].freq -= 1;
                self.main.pushBack(idx);
                self.main_second_chances += 1;
            } else {
                self.removeSlot(self.entries[idx].key);
                self.freeEntry(idx);
                self.main_evictions += 1;
                return;
            }
        }
    }

    fn evictSmall(self: *S3FifoCache) void {
        while (self.small.len > 0) {
            const idx = self.small.popFront();
            if (self.entries[idx].freq > 0) {
                // Promote to Main FIFO
                self.entries[idx].freq = 0;
                self.entries[idx].queue = .main;
                self.main.pushBack(idx);
                self.promotions_to_main += 1;
                if (self.main.len > self.cap_main) {
                    self.evictMain();
                }
            } else {
                // One-hit wonder: evict to Ghost queue
                const k = self.entries[idx].key;
                self.removeSlot(k);
                self.freeEntry(idx);
                self.ghost.push(k);
                self.small_evictions += 1;
                return;
            }
        }
    }

    fn ensureSpace(self: *S3FifoCache) void {
        while (self.small.len + self.main.len >= self.cap_small + self.cap_main) {
            if (self.small.len >= self.cap_small) {
                self.evictSmall();
            } else {
                self.evictMain();
            }
        }
    }

    pub fn get(self: *S3FifoCache, key: u64) ?u64 {
        const slot = self.findSlot(key) orelse {
            self.misses_count += 1;
            return null;
        };
        const idx: usize = @intCast(self.table[slot].val_idx);
        self.hits_count += 1;
        if (self.entries[idx].freq < 3) {
            self.entries[idx].freq += 1;
        }
        return self.entries[idx].val;
    }

    pub fn put(self: *S3FifoCache, key: u64, val: u64) void {
        if (self.findSlot(key)) |slot| {
            const idx: usize = @intCast(self.table[slot].val_idx);
            self.entries[idx].val = val;
            if (self.entries[idx].freq < 3) {
                self.entries[idx].freq += 1;
            }
            return;
        }

        const in_ghost = self.ghost.containsAndRemove(key);
        self.ensureSpace();

        const idx = self.allocEntry();
        if (in_ghost) {
            // Rescued from Ghost queue -> admit directly to Main FIFO
            self.ghost_rescues += 1;
            self.entries[idx] = .{
                .key = key,
                .val = val,
                .freq = 0,
                .queue = .main,
                .in_use = true,
            };
            self.main.pushBack(idx);
            if (self.main.len > self.cap_main) {
                self.evictMain();
            }
        } else {
            self.entries[idx] = .{
                .key = key,
                .val = val,
                .freq = 0,
                .queue = .small,
                .in_use = true,
            };
            self.small.pushBack(idx);
            if (self.small.len > self.cap_small) {
                self.evictSmall();
            }
        }
        self.insertSlot(key, @intCast(idx));
    }

    pub fn verifyIntegrity(self: *const S3FifoCache) bool {
        if (self.small.len > self.cap_small) return false;
        if (self.main.len > self.cap_main) return false;

        var active_count: usize = 0;
        for (self.entries) |e| {
            if (e.in_use) {
                active_count += 1;
                if (self.findSlot(e.key) == null) return false;
            }
        }
        if (active_count != self.small.len + self.main.len) return false;
        return true;
    }
};
