const std = @import("std");

pub const PAGE_SIZE: usize = 65536;
pub const NUM_CLASSES: usize = 8;
pub const CLASS_SIZES = [NUM_CLASSES]u32{ 16, 32, 64, 128, 256, 512, 1024, 2048 };
const SLAB_MAGIC: u32 = 0x534C_4142; // "SLAB"
const LARGE_MAGIC: u32 = 0x4C41_5247; // "LARG"
const NULL_IDX: u32 = 0xFFFF_FFFF;

pub const SlabHeader = extern struct {
    magic: u32,
    class_idx: u16,
    slot_size: u16,
    capacity: u32,
    used_count: u32,
    free_head: u32,
    next_slab: usize,
    slab_id: u32,
    reserved: u32,
};

pub const LargeHeader = extern struct {
    magic: u32,
    pages: u32,
    user_size: u32,
    reserved: u32,
};

pub const SlabStats = struct {
    pages_grown: u64 = 0,
    pages_reused: u64 = 0,
    zero_words_verified: u64 = 0,
    zero_check_failures: u64 = 0,
    slabs_created: u64 = 0,
    small_allocs: u64 = 0,
    small_frees: u64 = 0,
    large_allocs: u64 = 0,
    large_frees: u64 = 0,
    realloc_in_place: u64 = 0,
    realloc_moved: u64 = 0,
};

pub const SlabAllocator = struct {
    initialized: bool = false,
    base_page: usize = 0,
    committed_pages: usize = 0,
    next_page: usize = 0,
    class_heads: [NUM_CLASSES]usize = @splat(0),
    stats: SlabStats = .{},

    pub fn reset(self: *SlabAllocator) void {
        if (!self.initialized) {
            const cur = @wasmMemorySize(0);
            self.base_page = cur;
            self.committed_pages = cur;
            self.initialized = true;
        } else {
            // Re-zero previously grown pages so repeated benchmark() calls see
            // identical zero-initialized pages and produce bit-exact results.
            var p: usize = self.base_page;
            while (p < self.committed_pages) : (p += 1) {
                const ptr: [*]volatile u64 = @ptrFromInt(p * PAGE_SIZE);
                var i: usize = 0;
                while (i < PAGE_SIZE / 8) : (i += 1) {
                    ptr[i] = 0;
                }
            }
        }
        self.next_page = self.base_page;
        for (&self.class_heads) |*h| {
            h.* = 0;
        }
        self.stats = .{};
    }

    pub fn baseAddr(self: *const SlabAllocator) usize {
        return self.base_page * PAGE_SIZE;
    }

    fn acquirePages(self: *SlabAllocator, num_pages: usize) ?usize {
        const start_page = self.next_page;
        const needed_end = start_page + num_pages;
        if (needed_end > self.committed_pages) {
            const delta = needed_end - self.committed_pages;
            const prev = @wasmMemoryGrow(0, delta);
            if (prev == -1) {
                return null;
            }
            self.committed_pages = needed_end;
            self.stats.pages_grown += delta;
        } else {
            self.stats.pages_reused += num_pages;
        }

        // Verify every newly acquired page is zero-initialized before use.
        var p: usize = start_page;
        while (p < needed_end) : (p += 1) {
            const words: [*]const volatile u64 = @ptrFromInt(p * PAGE_SIZE);
            var w: usize = 0;
            while (w < PAGE_SIZE / 8) : (w += 1) {
                if (words[w] != 0) {
                    self.stats.zero_check_failures += 1;
                }
                self.stats.zero_words_verified += 1;
            }
        }

        self.next_page = needed_end;
        return start_page * PAGE_SIZE;
    }

    fn classForSize(size: usize) ?usize {
        var i: usize = 0;
        while (i < NUM_CLASSES) : (i += 1) {
            if (size <= CLASS_SIZES[i]) return i;
        }
        return null;
    }

    fn initSlab(self: *SlabAllocator, class_idx: usize) ?*SlabHeader {
        const page_addr = self.acquirePages(1) orelse return null;
        const hdr: *SlabHeader = @ptrFromInt(page_addr);
        const slot_size = CLASS_SIZES[class_idx];
        const hdr_aligned = (@sizeOf(SlabHeader) + 15) & ~@as(usize, 15);
        const avail = PAGE_SIZE - hdr_aligned;
        const cap: u32 = @intCast(avail / slot_size);

        hdr.* = .{
            .magic = SLAB_MAGIC,
            .class_idx = @intCast(class_idx),
            .slot_size = @intCast(slot_size),
            .capacity = cap,
            .used_count = 0,
            .free_head = 0,
            .next_slab = self.class_heads[class_idx],
            .slab_id = @intCast(self.stats.slabs_created),
            .reserved = 0,
        };

        // Build intrusive free-list inside the zeroed slab page.
        var idx: u32 = 0;
        while (idx < cap) : (idx += 1) {
            const slot_addr = page_addr + hdr_aligned + @as(usize, idx) * @as(usize, slot_size);
            const next_ptr: *u32 = @ptrFromInt(slot_addr);
            next_ptr.* = if (idx + 1 < cap) idx + 1 else NULL_IDX;
        }

        self.class_heads[class_idx] = page_addr;
        self.stats.slabs_created += 1;
        return hdr;
    }

    pub fn alloc(self: *SlabAllocator, size: usize) ?[*]u8 {
        const req = if (size == 0) 1 else size;
        if (classForSize(req)) |cidx| {
            var slab_addr = self.class_heads[cidx];
            var target_slab: ?*SlabHeader = null;
            while (slab_addr != 0) {
                const hdr: *SlabHeader = @ptrFromInt(slab_addr);
                if (hdr.free_head != NULL_IDX) {
                    target_slab = hdr;
                    break;
                }
                slab_addr = hdr.next_slab;
            }
            const hdr = target_slab orelse (self.initSlab(cidx) orelse return null);
            const slot_idx = hdr.free_head;
            const hdr_aligned = (@sizeOf(SlabHeader) + 15) & ~@as(usize, 15);
            const slot_addr = @intFromPtr(hdr) + hdr_aligned + @as(usize, slot_idx) * @as(usize, hdr.slot_size);
            const next_free: *const u32 = @ptrFromInt(slot_addr);
            hdr.free_head = next_free.*;
            hdr.used_count += 1;
            self.stats.small_allocs += 1;
            return @ptrFromInt(slot_addr);
        } else {
            const hdr_size = (@sizeOf(LargeHeader) + 15) & ~@as(usize, 15);
            const total = hdr_size + req;
            const num_pages = (total + PAGE_SIZE - 1) / PAGE_SIZE;
            const page_addr = self.acquirePages(num_pages) orelse return null;
            const lhdr: *LargeHeader = @ptrFromInt(page_addr);
            lhdr.* = .{
                .magic = LARGE_MAGIC,
                .pages = @intCast(num_pages),
                .user_size = @intCast(req),
                .reserved = 0,
            };
            self.stats.large_allocs += 1;
            return @ptrFromInt(page_addr + hdr_size);
        }
    }

    pub fn blockCapacity(ptr: [*]u8) usize {
        const addr = @intFromPtr(ptr);
        const page_addr = addr & ~@as(usize, PAGE_SIZE - 1);
        const magic_ptr: *const u32 = @ptrFromInt(page_addr);
        if (magic_ptr.* == SLAB_MAGIC) {
            const hdr: *const SlabHeader = @ptrFromInt(page_addr);
            return hdr.slot_size;
        }
        const lhdr: *const LargeHeader = @ptrFromInt(page_addr);
        const hdr_size = (@sizeOf(LargeHeader) + 15) & ~@as(usize, 15);
        return @as(usize, lhdr.pages) * PAGE_SIZE - hdr_size;
    }

    pub fn free(self: *SlabAllocator, ptr: [*]u8) void {
        const addr = @intFromPtr(ptr);
        const page_addr = addr & ~@as(usize, PAGE_SIZE - 1);
        const magic_ptr: *const u32 = @ptrFromInt(page_addr);
        if (magic_ptr.* == SLAB_MAGIC) {
            const hdr: *SlabHeader = @ptrFromInt(page_addr);
            const hdr_aligned = (@sizeOf(SlabHeader) + 15) & ~@as(usize, 15);
            const offset = addr - (page_addr + hdr_aligned);
            const slot_idx: u32 = @intCast(offset / @as(usize, hdr.slot_size));
            const next_ptr: *u32 = @ptrFromInt(addr);
            next_ptr.* = hdr.free_head;
            hdr.free_head = slot_idx;
            hdr.used_count -= 1;
            self.stats.small_frees += 1;
        } else if (magic_ptr.* == LARGE_MAGIC) {
            const lhdr: *LargeHeader = @ptrFromInt(page_addr);
            lhdr.magic = 0;
            self.stats.large_frees += 1;
        }
    }

    pub fn realloc(self: *SlabAllocator, ptr: ?[*]u8, new_size: usize) ?[*]u8 {
        const old_ptr = ptr orelse return self.alloc(new_size);
        const old_cap = blockCapacity(old_ptr);
        const req = if (new_size == 0) 1 else new_size;
        if (req <= old_cap) {
            // Stay in place unless shrinking dramatically from large to small class
            if (old_cap <= 2048 or req > 2048) {
                self.stats.realloc_in_place += 1;
                return old_ptr;
            }
        }
        const new_ptr = self.alloc(req) orelse return null;
        const copy_len = @min(old_cap, req);
        @memcpy(new_ptr[0..copy_len], old_ptr[0..copy_len]);
        self.free(old_ptr);
        self.stats.realloc_moved += 1;
        return new_ptr;
    }
};
