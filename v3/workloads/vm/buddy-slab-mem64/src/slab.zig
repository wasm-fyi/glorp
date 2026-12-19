const std = @import("std");
const buddy_mod = @import("buddy.zig");

extern "buddy_hint" fn arena64_zero_page(page_idx: i32, poison: i32) void;
extern "buddy_hint" fn arena64_copy_obj(dst64: u64, src64: u64, len: u32) void;
extern "buddy_hint" fn arena64_stamp_obj(addr64: u64, size: u32, tag: u64) u64;

pub const NUM_CLASSES: usize = 8;
pub const CLASS_SIZES = [NUM_CLASSES]u32{ 16, 32, 64, 128, 256, 512, 1024, 2048 };
const MAX_SLABS: usize = 256;

const SlabPage = struct {
    buddy_addr: u64,
    arena_page: i32,
    class_idx: u8,
    capacity: u16,
    in_use: u16,
    // Up to 4096 / 16 = 256 objects per 4 KiB slab page -> 4 * u64 bitmap
    free_bitmap: [4]u64,
    active: bool,
};

pub const SlabAllocator = struct {
    slabs: [MAX_SLABS]SlabPage,
    class_hint: [NUM_CLASSES]i32,
    arena_next_page: i32,
    fast_hits: u64,
    refills: u64,
    reclaimed_pages: u64,

    pub fn init(self: *SlabAllocator) void {
        for (&self.slabs) |*s| {
            s.* = .{
                .buddy_addr = 0,
                .arena_page = -1,
                .class_idx = 0,
                .capacity = 0,
                .in_use = 0,
                .free_bitmap = .{ 0, 0, 0, 0 },
                .active = false,
            };
        }
        for (&self.class_hint) |*h| {
            h.* = -1;
        }
        self.arena_next_page = 0;
        self.fast_hits = 0;
        self.refills = 0;
        self.reclaimed_pages = 0;
    }

    pub fn sizeToClass(size: u32) ?usize {
        for (CLASS_SIZES, 0..) |cs, idx| {
            if (size <= cs) return idx;
        }
        return null;
    }

    fn allocSlabPage(self: *SlabAllocator, buddy: *buddy_mod.BuddyAllocator, class_idx: usize) ?usize {
        const baddr = buddy.allocOrder(0) orelse return null;
        for (&self.slabs, 0..) |*s, idx| {
            if (!s.active) {
                const obj_size = CLASS_SIZES[class_idx];
                const cap: u16 = @intCast(4096 / obj_size);
                const page_idx: i32 = @intCast(idx);
                arena64_zero_page(page_idx, 0);

                s.buddy_addr = baddr;
                s.arena_page = page_idx;
                s.class_idx = @intCast(class_idx);
                s.capacity = cap;
                s.in_use = 0;
                s.active = true;

                // Mark `cap` objects as free (1 = free)
                s.free_bitmap = .{ 0, 0, 0, 0 };
                var rem: u16 = cap;
                var w: usize = 0;
                while (rem > 0 and w < 4) : (w += 1) {
                    if (rem >= 64) {
                        s.free_bitmap[w] = ~@as(u64, 0);
                        rem -= 64;
                    } else {
                        s.free_bitmap[w] = (@as(u64, 1) << @intCast(rem)) - 1;
                        rem = 0;
                    }
                }
                self.refills += 1;
                self.class_hint[class_idx] = @intCast(idx);
                return idx;
            }
        }
        buddy.freeOrder(baddr, 0);
        return null;
    }

    pub const AllocHandle = struct {
        slab_idx: u16,
        obj_idx: u16,
        arena_addr: u64,
        size: u32,
    };

    pub fn alloc(self: *SlabAllocator, buddy: *buddy_mod.BuddyAllocator, size: u32, tag: u64) ?AllocHandle {
        const cidx = sizeToClass(size) orelse return null;
        const hint = self.class_hint[cidx];
        if (hint >= 0) {
            const sidx: usize = @intCast(hint);
            if (self.slabs[sidx].active and self.slabs[sidx].class_idx == cidx and self.slabs[sidx].in_use < self.slabs[sidx].capacity) {
                @branchHint(.likely);
                self.fast_hits += 1;
                return self.allocFromSlab(sidx, tag);
            }
        }

        // Scan existing partial slabs for this size class
        for (self.slabs, 0..) |s, sidx| {
            if (s.active and s.class_idx == cidx and s.in_use < s.capacity) {
                self.class_hint[cidx] = @intCast(sidx);
                return self.allocFromSlab(sidx, tag);
            }
        }

        // Refill from memory64 buddy allocator
        const new_idx = self.allocSlabPage(buddy, cidx) orelse return null;
        return self.allocFromSlab(new_idx, tag);
    }

    fn allocFromSlab(self: *SlabAllocator, sidx: usize, tag: u64) ?AllocHandle {
        const s = &self.slabs[sidx];
        for (0..4) |w| {
            const word = s.free_bitmap[w];
            if (word != 0) {
                const bit: u6 = @intCast(@ctz(word));
                s.free_bitmap[w] &= ~(@as(u64, 1) << bit);
                s.in_use += 1;
                const obj_idx: u16 = @intCast(w * 64 + bit);
                const obj_sz = CLASS_SIZES[s.class_idx];
                const arena_addr = (@as(u64, @intCast(s.arena_page)) << 12) + @as(u64, obj_idx) * obj_sz;
                _ = arena64_stamp_obj(arena_addr, obj_sz, tag);
                return .{
                    .slab_idx = @intCast(sidx),
                    .obj_idx = obj_idx,
                    .arena_addr = arena_addr,
                    .size = obj_sz,
                };
            }
        }
        return null;
    }

    pub fn free(self: *SlabAllocator, buddy: *buddy_mod.BuddyAllocator, h: AllocHandle) u64 {
        const s = &self.slabs[h.slab_idx];
        const obj_sz = CLASS_SIZES[s.class_idx];
        const stamp = arena64_stamp_obj(h.arena_addr, obj_sz, 0xdeadbeef_00000000 ^ h.arena_addr);

        const w = h.obj_idx >> 6;
        const bit: u6 = @intCast(h.obj_idx & 63);
        s.free_bitmap[w] |= (@as(u64, 1) << bit);
        s.in_use -= 1;

        if (s.in_use == 0) {
            @branchHint(.unlikely);
            const cidx: usize = s.class_idx;
            if (self.class_hint[cidx] == @as(i32, @intCast(h.slab_idx))) {
                self.class_hint[cidx] = -1;
            }
            arena64_zero_page(s.arena_page, 0xa5);
            buddy.freeOrder(s.buddy_addr, 0);
            s.active = false;
            self.reclaimed_pages += 1;
        }
        return stamp;
    }

    pub fn cloneObject(h_dst: AllocHandle, h_src: AllocHandle) void {
        const len = @min(h_dst.size, h_src.size);
        arena64_copy_obj(h_dst.arena_addr, h_src.arena_addr, len);
    }
};
