pub const BusError = error{
    AddressErrorLoad,
    AddressErrorStore,
    BusFault,
};

pub const RAM_SIZE: usize = 2 * 1024 * 1024;
const ICACHE_LINES: usize = 256; // 4KB direct-mapped, 16-byte lines
const DCACHE_LINES: usize = 64; // 1KB direct-mapped, 16-byte lines

const CacheLine = struct {
    tag: u32 = 0,
    valid: bool = false,
};

pub const Bus = struct {
    ram: [RAM_SIZE]u8 = @splat(0),
    icache: [ICACHE_LINES]CacheLine = @splat(.{}),
    dcache: [DCACHE_LINES]CacheLine = @splat(.{}),

    // MMIO Timer & Status at 0x1F801000..0x1F8010FF
    timer_count: u32 = 0,
    timer_target: u32 = 0,
    timer_ctrl: u32 = 0,
    timer_irq: bool = false,
    mmio_scratch: [16]u32 = @splat(0),

    // Telemetry
    icache_hits: u64 = 0,
    icache_misses: u64 = 0,
    dcache_hits: u64 = 0,
    dcache_misses: u64 = 0,

    pub fn reset(self: *Bus) void {
        @memset(&self.ram, 0);
        @memset(&self.icache, CacheLine{});
        @memset(&self.dcache, CacheLine{});
        @memset(&self.mmio_scratch, 0);
        self.timer_count = 0;
        self.timer_target = 0;
        self.timer_ctrl = 0;
        self.timer_irq = false;
        self.icache_hits = 0;
        self.icache_misses = 0;
        self.dcache_hits = 0;
        self.dcache_misses = 0;
    }

    pub fn tickTimer(self: *Bus, cycles: u32) void {
        if ((self.timer_ctrl & 1) == 0) return;
        const prev = self.timer_count;
        self.timer_count +%= cycles;
        if (self.timer_target != 0 and prev < self.timer_target and self.timer_count >= self.timer_target) {
            self.timer_irq = true;
            if ((self.timer_ctrl & 2) != 0) {
                self.timer_count = 0; // auto-reload
            }
        }
    }

    pub inline fn translate(vaddr: u32) u32 {
        // KUSEG (0x00000000..0x7FFFFFFF), KSEG0 (0x80000000..0x9FFFFFFF), KSEG1 (0xA0000000..0xBFFFFFFF)
        if (vaddr >= 0x80000000 and vaddr < 0xC0000000) {
            return vaddr & 0x1FFFFFFF;
        }
        return vaddr;
    }

    inline fn isCached(vaddr: u32) bool {
        // KSEG1 (0xA0000000..0xBFFFFFFF) is uncached; KUSEG/KSEG0 are cached
        return !(vaddr >= 0xA0000000 and vaddr < 0xC0000000);
    }

    pub fn fetch32(self: *Bus, vaddr: u32) BusError!u32 {
        if ((vaddr & 3) != 0) return BusError.AddressErrorLoad;
        const paddr = translate(vaddr);
        if (paddr + 4 > RAM_SIZE) return BusError.BusFault;

        if (isCached(vaddr)) {
            const line_idx = (paddr >> 4) & (ICACHE_LINES - 1);
            const tag = paddr >> 12;
            if (self.icache[line_idx].valid and self.icache[line_idx].tag == tag) {
                self.icache_hits +%= 1;
            } else {
                self.icache[line_idx] = .{ .tag = tag, .valid = true };
                self.icache_misses +%= 1;
            }
        }

        const idx: usize = @intCast(paddr);
        return @as(u32, self.ram[idx]) |
            (@as(u32, self.ram[idx + 1]) << 8) |
            (@as(u32, self.ram[idx + 2]) << 16) |
            (@as(u32, self.ram[idx + 3]) << 24);
    }

    fn touchDCache(self: *Bus, vaddr: u32, paddr: u32, invalidate_only: bool) u32 {
        if (!isCached(vaddr)) return 2;
        const line_idx = (paddr >> 4) & (DCACHE_LINES - 1);
        const tag = paddr >> 10;
        if (invalidate_only) {
            self.dcache[line_idx].valid = false;
            return 0;
        }
        if (self.dcache[line_idx].valid and self.dcache[line_idx].tag == tag) {
            self.dcache_hits +%= 1;
            return 0;
        }
        self.dcache[line_idx] = .{ .tag = tag, .valid = true };
        self.dcache_misses +%= 1;
        return 3;
    }

    pub fn read8(self: *Bus, vaddr: u32) BusError!u8 {
        const paddr = translate(vaddr);
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            const w = try self.readMmio32(paddr & ~@as(u32, 3));
            const shift: u5 = @intCast((paddr & 3) * 8);
            return @truncate(w >> shift);
        }
        if (paddr >= RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        return self.ram[@intCast(paddr)];
    }

    pub fn read16(self: *Bus, vaddr: u32) BusError!u16 {
        if ((vaddr & 1) != 0) return BusError.AddressErrorLoad;
        const paddr = translate(vaddr);
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            const w = try self.readMmio32(paddr & ~@as(u32, 3));
            const shift: u5 = @intCast((paddr & 2) * 8);
            return @truncate(w >> shift);
        }
        if (paddr + 2 > RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        const idx: usize = @intCast(paddr);
        return @as(u16, self.ram[idx]) | (@as(u16, self.ram[idx + 1]) << 8);
    }

    pub fn read32(self: *Bus, vaddr: u32) BusError!u32 {
        if ((vaddr & 3) != 0) return BusError.AddressErrorLoad;
        const paddr = translate(vaddr);
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            return self.readMmio32(paddr);
        }
        if (paddr + 4 > RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        const idx: usize = @intCast(paddr);
        return @as(u32, self.ram[idx]) |
            (@as(u32, self.ram[idx + 1]) << 8) |
            (@as(u32, self.ram[idx + 2]) << 16) |
            (@as(u32, self.ram[idx + 3]) << 24);
    }

    pub fn write8(self: *Bus, vaddr: u32, val: u8, isc: bool) BusError!void {
        const paddr = translate(vaddr);
        if (isc) {
            _ = self.touchDCache(vaddr, paddr, true);
            return;
        }
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            const aligned = paddr & ~@as(u32, 3);
            var w = try self.readMmio32(aligned);
            const shift: u5 = @intCast((paddr & 3) * 8);
            w = (w & ~(@as(u32, 0xFF) << shift)) | (@as(u32, val) << shift);
            try self.writeMmio32(aligned, w);
            return;
        }
        if (paddr >= RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        self.ram[@intCast(paddr)] = val;
    }

    pub fn write16(self: *Bus, vaddr: u32, val: u16, isc: bool) BusError!void {
        if ((vaddr & 1) != 0) return BusError.AddressErrorStore;
        const paddr = translate(vaddr);
        if (isc) {
            _ = self.touchDCache(vaddr, paddr, true);
            return;
        }
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            const aligned = paddr & ~@as(u32, 3);
            var w = try self.readMmio32(aligned);
            const shift: u5 = @intCast((paddr & 2) * 8);
            w = (w & ~(@as(u32, 0xFFFF) << shift)) | (@as(u32, val) << shift);
            try self.writeMmio32(aligned, w);
            return;
        }
        if (paddr + 2 > RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        const idx: usize = @intCast(paddr);
        self.ram[idx] = @truncate(val);
        self.ram[idx + 1] = @truncate(val >> 8);
    }

    pub fn write32(self: *Bus, vaddr: u32, val: u32, isc: bool) BusError!void {
        if ((vaddr & 3) != 0) return BusError.AddressErrorStore;
        const paddr = translate(vaddr);
        if (isc) {
            _ = self.touchDCache(vaddr, paddr, true);
            return;
        }
        if (paddr >= 0x1F801000 and paddr < 0x1F801100) {
            try self.writeMmio32(paddr, val);
            return;
        }
        if (paddr + 4 > RAM_SIZE) return BusError.BusFault;
        _ = self.touchDCache(vaddr, paddr, false);
        const idx: usize = @intCast(paddr);
        self.ram[idx] = @truncate(val);
        self.ram[idx + 1] = @truncate(val >> 8);
        self.ram[idx + 2] = @truncate(val >> 16);
        self.ram[idx + 3] = @truncate(val >> 24);
    }

    // Direct aligned word load/store for LWL/LWR/SWL/SWR (never fails alignment)
    pub fn read32AlignedRaw(self: *Bus, vaddr: u32) BusError!u32 {
        return self.read32(vaddr & ~@as(u32, 3));
    }

    pub fn write32AlignedRaw(self: *Bus, vaddr: u32, val: u32, isc: bool) BusError!void {
        return self.write32(vaddr & ~@as(u32, 3), val, isc);
    }

    fn readMmio32(self: *const Bus, paddr: u32) BusError!u32 {
        const off = paddr - 0x1F801000;
        return switch (off) {
            0x00 => self.timer_count,
            0x04 => self.timer_target,
            0x08 => self.timer_ctrl | (if (self.timer_irq) @as(u32, 1) << 10 else 0),
            0x40...0x7C => self.mmio_scratch[(off - 0x40) >> 2],
            else => 0,
        };
    }

    fn writeMmio32(self: *Bus, paddr: u32, val: u32) BusError!void {
        const off = paddr - 0x1F801000;
        switch (off) {
            0x00 => self.timer_count = val,
            0x04 => self.timer_target = val,
            0x08 => {
                self.timer_ctrl = val & 0x03;
                if ((val & (1 << 10)) != 0) self.timer_irq = false; // W1C
            },
            0x40...0x7C => self.mmio_scratch[(off - 0x40) >> 2] = val,
            else => {},
        }
    }
};
