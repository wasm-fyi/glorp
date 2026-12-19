/// Sv39 3-level MMU, 64-entry 4-way SIMD-probed TLB, and 2 MiB Memory64 physical RAM.
const std = @import("std");

pub const RAM_BASE: u64 = 0x8000_0000;
pub const RAM_SIZE: usize = 2 * 1024 * 1024; // 2 MiB physical RAM in memory64

pub const PTE_V: u64 = 1 << 0;
pub const PTE_R: u64 = 1 << 1;
pub const PTE_W: u64 = 1 << 2;
pub const PTE_X: u64 = 1 << 3;
pub const PTE_U: u64 = 1 << 4;
pub const PTE_G: u64 = 1 << 5;
pub const PTE_A: u64 = 1 << 6;
pub const PTE_D: u64 = 1 << 7;

pub const AccessKind = enum {
    fetch,
    load,
    store,
};

pub const PrivMode = enum(u2) {
    user = 0,
    supervisor = 1,
    machine = 3,
};

pub const TranslateError = error{
    FetchPageFault,
    LoadPageFault,
    StorePageFault,
    AccessFault,
};

const TLB_SETS: usize = 16;
const TLB_WAYS: usize = 4;

const TlbSet = struct {
    // 4-way tag vector: ((asid << 48) | vpn) | (valid ? 0 : INVALID_MARK)
    tags: @Vector(4, u64),
    ppns: [TLB_WAYS]u64,
    flags: [TLB_WAYS]u8,
    rr_next: u2,
};

const INVALID_TAG: u64 = 0xFFFF_FFFF_FFFF_FFFF;

pub const Mmu = struct {
    ram: []u8,
    tlb: [TLB_SETS]TlbSet,
    tlb_hits: u64,
    tlb_misses: u64,
    page_walks: u64,

    pub fn init(ram_buf: []u8) Mmu {
        var m = Mmu{
            .ram = ram_buf,
            .tlb = undefined,
            .tlb_hits = 0,
            .tlb_misses = 0,
            .page_walks = 0,
        };
        m.flushTlb();
        return m;
    }

    pub fn flushTlb(self: *Mmu) void {
        for (&self.tlb) |*set| {
            set.tags = @splat(INVALID_TAG);
            set.ppns = .{ 0, 0, 0, 0 };
            set.flags = .{ 0, 0, 0, 0 };
            set.rr_next = 0;
        }
    }

    pub fn flushTlbVaddr(self: *Mmu, va: u64) void {
        const vpn = (va >> 12) & 0x7FF_FFFF;
        const set_idx: usize = @intCast(vpn & (TLB_SETS - 1));
        const set = &self.tlb[set_idx];
        var arr: [4]u64 = set.tags;
        for (0..TLB_WAYS) |w| {
            if ((arr[w] & 0x7FF_FFFF) == vpn) {
                arr[w] = INVALID_TAG;
                set.flags[w] = 0;
            }
        }
        set.tags = arr;
    }

    inline fn physOffset(self: *const Mmu, pa: u64, width: usize) TranslateError!usize {
        if (pa < RAM_BASE) return TranslateError.AccessFault;
        const off = pa - RAM_BASE;
        if (off + width > self.ram.len) return TranslateError.AccessFault;
        return @intCast(off);
    }

    pub fn readPhys8(self: *const Mmu, pa: u64) TranslateError!u8 {
        const off = try self.physOffset(pa, 1);
        return self.ram[off];
    }

    pub fn readPhys16(self: *const Mmu, pa: u64) TranslateError!u16 {
        const off = try self.physOffset(pa, 2);
        return std.mem.readInt(u16, self.ram[off..][0..2], .little);
    }

    pub fn readPhys32(self: *const Mmu, pa: u64) TranslateError!u32 {
        const off = try self.physOffset(pa, 4);
        return std.mem.readInt(u32, self.ram[off..][0..4], .little);
    }

    pub fn readPhys64(self: *const Mmu, pa: u64) TranslateError!u64 {
        const off = try self.physOffset(pa, 8);
        return std.mem.readInt(u64, self.ram[off..][0..8], .little);
    }

    pub fn writePhys8(self: *Mmu, pa: u64, v: u8) TranslateError!void {
        const off = try self.physOffset(pa, 1);
        self.ram[off] = v;
    }

    pub fn writePhys16(self: *Mmu, pa: u64, v: u16) TranslateError!void {
        const off = try self.physOffset(pa, 2);
        std.mem.writeInt(u16, self.ram[off..][0..2], v, .little);
    }

    pub fn writePhys32(self: *Mmu, pa: u64, v: u32) TranslateError!void {
        const off = try self.physOffset(pa, 4);
        std.mem.writeInt(u32, self.ram[off..][0..4], v, .little);
    }

    pub fn writePhys64(self: *Mmu, pa: u64, v: u64) TranslateError!void {
        const off = try self.physOffset(pa, 8);
        std.mem.writeInt(u64, self.ram[off..][0..8], v, .little);
    }

    inline fn faultFor(kind: AccessKind) TranslateError {
        return switch (kind) {
            .fetch => TranslateError.FetchPageFault,
            .load => TranslateError.LoadPageFault,
            .store => TranslateError.StorePageFault,
        };
    }

    inline fn checkPerms(pte_flags: u8, priv: PrivMode, kind: AccessKind, sum: bool, mxr: bool) bool {
        const r = (pte_flags & @as(u8, @truncate(PTE_R))) != 0;
        const w = (pte_flags & @as(u8, @truncate(PTE_W))) != 0;
        const x = (pte_flags & @as(u8, @truncate(PTE_X))) != 0;
        const u = (pte_flags & @as(u8, @truncate(PTE_U))) != 0;
        if (priv == .user and !u) return false;
        if (priv == .supervisor and u) {
            if (kind == .fetch or !sum) return false;
        }
        return switch (kind) {
            .fetch => x,
            .load => r or (mxr and x),
            .store => w,
        };
    }

    /// Translate virtual address via Sv39 (when satp.MODE == 8 and priv != machine)
    pub fn translate(
        self: *Mmu,
        va: u64,
        kind: AccessKind,
        priv: PrivMode,
        satp: u64,
        sstatus: u64,
    ) TranslateError!u64 {
        const mode = satp >> 60;
        if (priv == .machine or mode != 8) {
            return va;
        }

        // Canonical Sv39 check: bits 63..39 must all equal bit 38
        const sign_ext: u64 = @bitCast(@as(i64, @bitCast(va << 25)) >> 25);
        if (sign_ext != va) {
            return faultFor(kind);
        }

        const sum = ((sstatus >> 18) & 1) != 0;
        const mxr = ((sstatus >> 19) & 1) != 0;
        const asid = (satp >> 44) & 0xFFFF;
        const vpn = (va >> 12) & 0x7FF_FFFF;
        const tag = (asid << 40) | vpn;
        const set_idx: usize = @intCast(vpn & (TLB_SETS - 1));
        const set = &self.tlb[set_idx];

        // SIMD 4-way parallel TLB tag probe!
        const probe: @Vector(4, u64) = @splat(tag);
        const matches = set.tags == probe;
        const mask: u4 = @bitCast(matches);
        if (mask != 0) {
            const way: usize = @ctz(mask);
            const fl = set.flags[way];
            if (checkPerms(fl, priv, kind, sum, mxr) and
                (kind != .store or (fl & @as(u8, @truncate(PTE_D))) != 0))
            {
                self.tlb_hits += 1;
                return (set.ppns[way] << 12) | (va & 0xFFF);
            }
        }

        // TLB miss -> 3-level Sv39 hardware page table walk!
        self.tlb_misses += 1;
        self.page_walks += 1;

        const vpns = [3]u64{
            (va >> 12) & 0x1FF,
            (va >> 21) & 0x1FF,
            (va >> 30) & 0x1FF,
        };

        var pt_pa: u64 = (satp & 0xFFF_FFFF_FFFF) << 12;
        var level: i32 = 2;
        while (level >= 0) : (level -= 1) {
            const lvl: usize = @intCast(level);
            const pte_pa = pt_pa + vpns[lvl] * 8;
            const pte = self.readPhys64(pte_pa) catch return faultFor(kind);
            if ((pte & PTE_V) == 0) return faultFor(kind);
            const r = (pte & PTE_R) != 0;
            const w = (pte & PTE_W) != 0;
            const x = (pte & PTE_X) != 0;
            if (!r and w) return faultFor(kind); // reserved encoding

            if (r or x) {
                // Leaf PTE found
                var fl: u8 = @truncate(pte & 0xFF);
                if (!checkPerms(fl, priv, kind, sum, mxr)) return faultFor(kind);

                // Misaligned superpage check
                if (lvl > 0) {
                    const low_ppn_mask = (@as(u64, 1) << @intCast(lvl * 9)) - 1;
                    if (((pte >> 10) & low_ppn_mask) != 0) return faultFor(kind);
                }

                // Hardware Accessed / Dirty bit update
                var new_pte = pte | PTE_A;
                if (kind == .store) new_pte |= PTE_D;
                if (new_pte != pte) {
                    self.writePhys64(pte_pa, new_pte) catch return faultFor(kind);
                    fl = @truncate(new_pte & 0xFF);
                }

                var leaf_ppn = (pte >> 10) & 0xFFF_FFFF_FFFF;
                if (lvl == 1) {
                    leaf_ppn = (leaf_ppn & ~@as(u64, 0x1FF)) | vpns[0];
                } else if (lvl == 2) {
                    leaf_ppn = (leaf_ppn & ~@as(u64, 0x3FFFF)) | (vpns[1] << 9) | vpns[0];
                }

                // Insert into 4-way TLB
                const way: usize = set.rr_next;
                set.rr_next +%= 1;
                var arr: [4]u64 = set.tags;
                arr[way] = tag;
                set.tags = arr;
                set.ppns[way] = leaf_ppn;
                set.flags[way] = fl;

                return (leaf_ppn << 12) | (va & 0xFFF);
            } else {
                // Non-leaf pointer to next level page table
                if (lvl == 0) return faultFor(kind);
                pt_pa = ((pte >> 10) & 0xFFF_FFFF_FFFF) << 12;
            }
        }
        return faultFor(kind);
    }
};
