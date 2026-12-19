const std = @import("std");

// External Wasm 3.0 exceptions runtime (src/ub_exn_rt.wat)
pub extern "ub_rt" fn ub_reset() void;
pub extern "ub_rt" fn ub_throw(code: i32, prov: u64) noreturn;
pub extern "ub_rt" fn ub_try_run(prog_idx: i32) u64;
pub extern "ub_rt" fn ub_stat_throws() i32;

pub const UB_NONE: i32 = 0;
pub const UB_USE_AFTER_FREE: i32 = 1;
pub const UB_OUT_OF_BOUNDS: i32 = 2;
pub const UB_ALIASING: i32 = 3;
pub const UB_WRITE_TO_RO: i32 = 4;
pub const UB_PROTECTED_POP: i32 = 5;
pub const UB_DOUBLE_FREE: i32 = 6;

pub const Permission = enum(u8) {
    Unique = 0,
    SharedReadWrite = 1,
    SharedReadOnly = 2,
    Disabled = 3,
};

pub const BorrowItem = struct {
    tag: u32 = 0,
    perm: Permission = .Disabled,
    protector_depth: u16 = 0, // 0 = unprotected, >0 = protected by call frame depth
};

pub const MAX_STACK_ITEMS: usize = 16;
pub const MAX_WORDS: usize = 1024;
pub const MAX_ALLOCS: usize = 64;
pub const MEM64_ARENA_WORDS: usize = 4096;

pub const BorrowStack = struct {
    items: [MAX_STACK_ITEMS]BorrowItem = @splat(.{}),
    len: u8 = 0,

    pub fn push(self: *BorrowStack, item: BorrowItem) void {
        if (self.len >= MAX_STACK_ITEMS) {
            // Shift oldest unprotected item if full
            var i: usize = 1;
            while (i < MAX_STACK_ITEMS) : (i += 1) {
                self.items[i - 1] = self.items[i];
            }
            self.items[MAX_STACK_ITEMS - 1] = item;
        } else {
            self.items[self.len] = item;
            self.len += 1;
        }
    }

    pub fn findTag(self: *const BorrowStack, tag: u32) ?usize {
        var i: usize = self.len;
        while (i > 0) {
            i -= 1;
            if (self.items[i].tag == tag) return i;
        }
        return null;
    }
};

pub const AllocMeta = struct {
    id: u32 = 0,
    mem_word_off: usize = 0,
    byte_size: u64 = 0,
    live: bool = false,
    root_tag: u32 = 0,
};

pub const MirPtr = struct {
    addr: u64 = 0, // 64-bit byte address (alloc_base + offset)
    alloc_id: u32 = 0,
    tag: u32 = 0,
    offset: u64 = 0,

    pub fn packProv(self: MirPtr) u64 {
        return (@as(u64, self.alloc_id) << 32) | @as(u64, self.tag);
    }
};

pub const SBState = struct {
    ram: [MEM64_ARENA_WORDS]u64 align(16) = @splat(0),
    stacks: [MEM64_ARENA_WORDS]BorrowStack = @splat(.{}),
    allocs: [MAX_ALLOCS]AllocMeta = @splat(.{}),
    next_alloc_id: u32 = 1,
    next_word: usize = 0,
    next_tag: u32 = 1,
    call_depth: u16 = 0,

    // Telemetry
    stat_allocs: u64 = 0,
    stat_frees: u64 = 0,
    stat_reads: u64 = 0,
    stat_writes: u64 = 0,
    stat_retags: u64 = 0,
    stat_items_popped: u64 = 0,

    pub fn reset(self: *SBState) void {
        @memset(&self.ram, 0);
        for (0..MAX_ALLOCS) |i| self.allocs[i] = .{};
        self.next_alloc_id = 1;
        self.next_word = 0;
        self.next_tag = 1;
        self.call_depth = 0;
        self.stat_allocs = 0;
        self.stat_frees = 0;
        self.stat_reads = 0;
        self.stat_writes = 0;
        self.stat_retags = 0;
        self.stat_items_popped = 0;
    }

    pub fn alloc(self: *SBState, byte_size: u64) MirPtr {
        const words: usize = @intCast((byte_size + 7) / 8);
        const w = if (words == 0) 1 else words;
        const id = self.next_alloc_id;
        self.next_alloc_id += 1;
        const slot = &self.allocs[id];
        const woff = self.next_word;
        self.next_word += w;
        const rtag = self.next_tag;
        self.next_tag += 1;

        slot.* = .{
            .id = id,
            .mem_word_off = woff,
            .byte_size = byte_size,
            .live = true,
            .root_tag = rtag,
        };
        for (0..w) |i| {
            self.ram[woff + i] = 0;
            self.stacks[woff + i] = .{};
            self.stacks[woff + i].push(.{ .tag = rtag, .perm = .Unique, .protector_depth = 0 });
        }
        self.stat_allocs += 1;
        return .{
            .addr = (@as(u64, id) << 32),
            .alloc_id = id,
            .tag = rtag,
            .offset = 0,
        };
    }

    fn resolveWord(self: *const SBState, ptr: MirPtr) usize {
        if (ptr.alloc_id == 0 or ptr.alloc_id >= self.next_alloc_id) {
            ub_throw(UB_USE_AFTER_FREE, ptr.packProv());
        }
        const meta = &self.allocs[ptr.alloc_id];
        if (!meta.live) {
            ub_throw(UB_USE_AFTER_FREE, ptr.packProv());
        }
        if (ptr.offset + 8 > meta.byte_size) {
            ub_throw(UB_OUT_OF_BOUNDS, ptr.packProv());
        }
        return meta.mem_word_off + @as(usize, @intCast(ptr.offset / 8));
    }

    pub fn readU64(self: *SBState, ptr: MirPtr) u64 {
        self.stat_reads += 1;
        const widx = self.resolveWord(ptr);
        const st = &self.stacks[widx];
        const pos = st.findTag(ptr.tag) orelse ub_throw(UB_ALIASING, ptr.packProv());
        if (st.items[pos].perm == .Disabled) {
            ub_throw(UB_ALIASING, ptr.packProv());
        }
        // Reading through `pos`: disable any Unique items strictly above `pos`
        var k: usize = st.len;
        while (k > pos + 1) {
            k -= 1;
            if (st.items[k].perm == .Unique) {
                if (st.items[k].protector_depth > 0) {
                    ub_throw(UB_PROTECTED_POP, ptr.packProv());
                }
                st.items[k].perm = .Disabled;
                self.stat_items_popped += 1;
            }
        }
        return self.ram[widx];
    }

    pub fn writeU64(self: *SBState, ptr: MirPtr, val: u64) void {
        self.stat_writes += 1;
        const widx = self.resolveWord(ptr);
        const st = &self.stacks[widx];
        const pos = st.findTag(ptr.tag) orelse ub_throw(UB_ALIASING, ptr.packProv());
        const perm = st.items[pos].perm;
        if (perm == .SharedReadOnly or perm == .Disabled) {
            ub_throw(UB_WRITE_TO_RO, ptr.packProv());
        }
        // Pop all items above `pos` (checking protectors!)
        while (st.len > pos + 1) {
            const top = st.items[st.len - 1];
            if (top.protector_depth > 0) {
                ub_throw(UB_PROTECTED_POP, ptr.packProv());
            }
            st.len -= 1;
            self.stat_items_popped += 1;
        }
        self.ram[widx] = val;
    }

    pub fn retag(self: *SBState, ptr: MirPtr, new_perm: Permission, protect: bool) MirPtr {
        self.stat_retags += 1;
        const widx = self.resolveWord(ptr);
        const st = &self.stacks[widx];
        const pos = st.findTag(ptr.tag) orelse ub_throw(UB_ALIASING, ptr.packProv());
        if (st.items[pos].perm == .Disabled) {
            ub_throw(UB_ALIASING, ptr.packProv());
        }
        if (new_perm == .Unique) {
            if (st.items[pos].perm == .SharedReadOnly) {
                ub_throw(UB_WRITE_TO_RO, ptr.packProv());
            }
            while (st.len > pos + 1) {
                const top = st.items[st.len - 1];
                if (top.protector_depth > 0) {
                    ub_throw(UB_PROTECTED_POP, ptr.packProv());
                }
                st.len -= 1;
                self.stat_items_popped += 1;
            }
        }
        const ntag = self.next_tag;
        self.next_tag += 1;
        const prot: u16 = if (protect) self.call_depth else 0;
        st.push(.{ .tag = ntag, .perm = new_perm, .protector_depth = prot });
        var out = ptr;
        out.tag = ntag;
        return out;
    }

    pub fn dealloc(self: *SBState, ptr: MirPtr) void {
        if (ptr.alloc_id == 0 or ptr.alloc_id >= self.next_alloc_id) {
            ub_throw(UB_DOUBLE_FREE, ptr.packProv());
        }
        const meta = &self.allocs[ptr.alloc_id];
        if (!meta.live) {
            ub_throw(UB_DOUBLE_FREE, ptr.packProv());
        }
        const words: usize = @intCast((meta.byte_size + 7) / 8);
        const w = if (words == 0) 1 else words;
        for (0..w) |wi| {
            const st = &self.stacks[meta.mem_word_off + wi];
            for (0..st.len) |si| {
                if (st.items[si].protector_depth > 0) {
                    ub_throw(UB_PROTECTED_POP, ptr.packProv());
                }
            }
        }
        meta.live = false;
        self.stat_frees += 1;
    }

    pub fn releaseProtectors(self: *SBState, depth: u16) void {
        for (0..self.next_word) |wi| {
            const st = &self.stacks[wi];
            for (0..st.len) |si| {
                if (st.items[si].protector_depth == depth) {
                    st.items[si].protector_depth = 0;
                }
            }
        }
    }
};
