const std = @import("std");

pub const ARENA_SIZE: usize = 256 * 1024;
pub const MAX_HANDLES: usize = 1024;
pub const MAX_ROOTS: usize = 128;
pub const NULL_HANDLE: u32 = 0xFFFFFFFF;
pub const INVALID_OFFSET: u32 = 0xFFFFFFFF;

pub const HandleSlot = struct {
    offset: u32,
    size: u32,
    aligned_size: u32,
    tag: u16,
    gen: u16,
    marked: bool,
    active: bool,
    child_count: u8,
    children: [4]u32,
    expected_hash: u64,
};

pub const CompactionStats = struct {
    compactions: u32,
    objects_relocated: u64,
    bytes_copied: u64,
    bytes_poisoned: u64,
    objects_freed: u64,
};

fn alignUp8(n: u32) u32 {
    return (n + 7) & ~@as(u32, 7);
}

pub const ArenaHeap = struct {
    arena: [ARENA_SIZE]u8 align(16),
    handles: [MAX_HANDLES]HandleSlot,
    free_stack: [MAX_HANDLES]u32,
    free_top: usize,
    roots: [MAX_ROOTS]u32,
    root_count: usize,
    bump: u32,
    stats: CompactionStats,

    // Scratch buffers for mark queue and offset-sorted compaction order
    mark_queue: [MAX_HANDLES]u32,
    live_order: [MAX_HANDLES]u16,

    pub fn reset(self: *ArenaHeap) void {
        @memset(self.arena[0..], 0);
        self.bump = 0;
        self.root_count = 0;
        self.stats = .{
            .compactions = 0,
            .objects_relocated = 0,
            .bytes_copied = 0,
            .bytes_poisoned = 0,
            .objects_freed = 0,
        };
        for (0..MAX_HANDLES) |i| {
            self.handles[i] = .{
                .offset = INVALID_OFFSET,
                .size = 0,
                .aligned_size = 0,
                .tag = 0,
                .gen = 1,
                .marked = false,
                .active = false,
                .child_count = 0,
                .children = .{ NULL_HANDLE, NULL_HANDLE, NULL_HANDLE, NULL_HANDLE },
                .expected_hash = 0,
            };
            self.free_stack[i] = @intCast(MAX_HANDLES - 1 - i);
        }
        self.free_top = MAX_HANDLES;
    }

    fn unpack(handle: u32) struct { idx: usize, gen: u16 } {
        return .{
            .idx = @intCast(handle & 0xFFFF),
            .gen = @intCast(handle >> 16),
        };
    }

    fn pack(idx: usize, gen: u16) u32 {
        return (@as(u32, gen) << 16) | @as(u32, @intCast(idx));
    }

    pub fn getSlice(self: *ArenaHeap, handle: u32) ?[]u8 {
        if (handle == NULL_HANDLE) return null;
        const u = unpack(handle);
        if (u.idx >= MAX_HANDLES) return null;
        const slot = &self.handles[u.idx];
        if (!slot.active or slot.gen != u.gen or slot.offset == INVALID_OFFSET) return null;
        return self.arena[slot.offset .. slot.offset + slot.size];
    }

    pub fn addRoot(self: *ArenaHeap, handle: u32) bool {
        if (self.root_count >= MAX_ROOTS) return false;
        self.roots[self.root_count] = handle;
        self.root_count += 1;
        return true;
    }

    pub fn setRoot(self: *ArenaHeap, slot_idx: usize, handle: u32) void {
        if (slot_idx < self.root_count) {
            self.roots[slot_idx] = handle;
        }
    }

    pub fn linkChild(self: *ArenaHeap, parent_h: u32, child_h: u32) bool {
        if (parent_h == NULL_HANDLE or child_h == NULL_HANDLE) return false;
        const u = unpack(parent_h);
        if (u.idx >= MAX_HANDLES) return false;
        var slot = &self.handles[u.idx];
        if (!slot.active or slot.gen != u.gen) return false;
        if (slot.child_count >= 4) return false;
        slot.children[slot.child_count] = child_h;
        slot.child_count += 1;
        return true;
    }

    pub fn allocFilled(self: *ArenaHeap, size: u32, tag: u16, seed: u64) ?u32 {
        if (size == 0) return null;
        const aligned = alignUp8(size);
        if (self.bump + aligned > ARENA_SIZE or self.free_top == 0) {
            self.markAndCompact();
            if (self.bump + aligned > ARENA_SIZE or self.free_top == 0) {
                return null;
            }
        }

        self.free_top -= 1;
        const idx: usize = @intCast(self.free_stack[self.free_top]);
        const off = self.bump;
        self.bump += aligned;

        var slot = &self.handles[idx];
        slot.offset = off;
        slot.size = size;
        slot.aligned_size = aligned;
        slot.tag = tag;
        slot.marked = false;
        slot.active = true;
        slot.child_count = 0;
        slot.children = .{ NULL_HANDLE, NULL_HANDLE, NULL_HANDLE, NULL_HANDLE };

        // Fill payload deterministically using SplitMix64
        var rng = seed ^ (@as(u64, idx) *% 0x9e3779b97f4a7c15);
        var p: usize = 0;
        while (p < size) : (p += 1) {
            if ((p & 7) == 0) {
                rng +%= 0x9e3779b97f4a7c15;
                var z = rng;
                z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
                z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
                rng = z ^ (z >> 31);
            }
            self.arena[off + p] = @truncate(rng >> @intCast((p & 7) * 8));
        }
        // Zero padding bytes
        if (aligned > size) {
            @memset(self.arena[off + size .. off + aligned], 0);
        }
        slot.expected_hash = std.hash.Wyhash.hash(0, self.arena[off .. off + size]);
        return pack(idx, slot.gen);
    }

    pub fn markAndCompact(self: *ArenaHeap) void {
        self.stats.compactions += 1;

        for (0..MAX_HANDLES) |i| {
            self.handles[i].marked = false;
        }

        // 1. Mark phase: BFS from roots across handle graph
        var qh: usize = 0;
        var qt: usize = 0;
        for (0..self.root_count) |r| {
            const h = self.roots[r];
            if (h == NULL_HANDLE) continue;
            const u = unpack(h);
            if (u.idx < MAX_HANDLES) {
                var slot = &self.handles[u.idx];
                if (slot.active and slot.gen == u.gen and !slot.marked) {
                    slot.marked = true;
                    self.mark_queue[qt] = @intCast(u.idx);
                    qt += 1;
                }
            }
        }

        while (qh < qt) {
            const idx: usize = @intCast(self.mark_queue[qh]);
            qh += 1;
            const slot = &self.handles[idx];
            for (0..slot.child_count) |c| {
                const ch = slot.children[c];
                if (ch == NULL_HANDLE) continue;
                const cu = unpack(ch);
                if (cu.idx < MAX_HANDLES) {
                    var cslot = &self.handles[cu.idx];
                    if (cslot.active and cslot.gen == cu.gen and !cslot.marked) {
                        cslot.marked = true;
                        self.mark_queue[qt] = @intCast(cu.idx);
                        qt += 1;
                    }
                }
            }
        }

        // 2. Sweep unmarked handles and collect marked handles for compaction
        var live_cnt: usize = 0;
        for (0..MAX_HANDLES) |i| {
            var slot = &self.handles[i];
            if (!slot.active) continue;
            if (slot.marked) {
                self.live_order[live_cnt] = @intCast(i);
                live_cnt += 1;
            } else {
                slot.active = false;
                slot.offset = INVALID_OFFSET;
                slot.size = 0;
                slot.aligned_size = 0;
                slot.child_count = 0;
                slot.gen +%= 1;
                if (slot.gen == 0) slot.gen = 1;
                self.free_stack[self.free_top] = @intCast(i);
                self.free_top += 1;
                self.stats.objects_freed += 1;
            }
        }

        // Sort live handles by ascending arena offset so sliding copy is strictly left-to-right
        const Ctx = struct {
            handles: *[MAX_HANDLES]HandleSlot,
            pub fn lessThan(ctx: @This(), a: u16, b: u16) bool {
                return ctx.handles[a].offset < ctx.handles[b].offset;
            }
        };
        std.sort.pdq(u16, self.live_order[0..live_cnt], Ctx{ .handles = &self.handles }, Ctx.lessThan);

        // 3. Sliding bulk compaction via overlapping memory.copy (copyForwards)
        const old_bump = self.bump;
        var write_cursor: u32 = 0;
        for (0..live_cnt) |k| {
            const idx: usize = self.live_order[k];
            var slot = &self.handles[idx];
            const src_off = slot.offset;
            const len = slot.aligned_size;
            if (src_off != write_cursor) {
                // Uses Wasm bulk-memory `memory.copy`, explicitly safe for overlapping left shifts
                std.mem.copyForwards(
                    u8,
                    self.arena[write_cursor .. write_cursor + len],
                    self.arena[src_off .. src_off + len],
                );
                slot.offset = write_cursor;
                self.stats.objects_relocated += 1;
                self.stats.bytes_copied += len;
            }
            write_cursor += len;
        }

        // 4. Zero-poison freed tail via Wasm bulk-memory `memory.fill`
        if (old_bump > write_cursor) {
            @memset(self.arena[write_cursor..old_bump], 0);
            self.stats.bytes_poisoned += (old_bump - write_cursor);
        }
        self.bump = write_cursor;
    }

    pub fn verifyIntegrity(self: *const ArenaHeap) bool {
        // Verify tail is cleanly zero-poisoned
        var zcheck: usize = self.bump;
        while (zcheck < @min(@as(usize, self.bump) + 256, ARENA_SIZE)) : (zcheck += 1) {
            if (self.arena[zcheck] != 0) return false;
        }
        // Verify every active handle's payload Wyhash matches expected_hash and blocks fit within bump
        for (0..MAX_HANDLES) |i| {
            const slot = &self.handles[i];
            if (!slot.active) continue;
            if (slot.offset + slot.aligned_size > self.bump) return false;
            const actual_hash = std.hash.Wyhash.hash(0, self.arena[slot.offset .. slot.offset + slot.size]);
            if (actual_hash != slot.expected_hash) return false;
        }
        return true;
    }
};
