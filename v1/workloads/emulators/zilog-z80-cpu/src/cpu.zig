const std = @import("std");

pub const FLAG_C: u8 = 0x01; // Carry
pub const FLAG_N: u8 = 0x02; // Add/Subtract
pub const FLAG_PV: u8 = 0x04; // Parity/Overflow
pub const FLAG_X: u8 = 0x08; // Undocumented bit 3 (F3)
pub const FLAG_H: u8 = 0x10; // Half-carry
pub const FLAG_Y: u8 = 0x20; // Undocumented bit 5 (F5)
pub const FLAG_Z: u8 = 0x40; // Zero
pub const FLAG_S: u8 = 0x80; // Sign

/// Precomputed S, Z, Y, X flags for any 8-bit value
pub const SZXY_TABLE: [256]u8 = blk: {
    @setEvalBranchQuota(2000);
    var t: [256]u8 = undefined;
    for (0..256) |v| {
        const b: u8 = @intCast(v);
        var f: u8 = b & (FLAG_S | FLAG_Y | FLAG_X);
        if (b == 0) f |= FLAG_Z;
        t[v] = f;
    }
    break :blk t;
};

/// Precomputed S, Z, Y, X, P (even parity) flags for any 8-bit value
pub const SZXYP_TABLE: [256]u8 = blk: {
    @setEvalBranchQuota(2000);
    var t: [256]u8 = undefined;
    for (0..256) |v| {
        const b: u8 = @intCast(v);
        var f: u8 = SZXY_TABLE[v];
        if ((@popCount(b) & 1) == 0) f |= FLAG_PV;
        t[v] = f;
    }
    break :blk t;
};

pub const IoBus = struct {
    ports: [256]u8 = @splat(0),
    fifo: [64]u8 = @splat(0),
    fifo_head: u8 = 0,
    fifo_tail: u8 = 0,
    irq_pending: bool = false,
    nmi_pending: bool = false,
    irq_bus_byte: u8 = 0xFF,
    timer_period: u32 = 0,
    timer_counter: u32 = 0,
    irq_count: u32 = 0,
    nmi_count: u32 = 0,
    io_hash: u64 = 14695981039346656037,
    acc_crc: u16 = 0xFFFF,

    pub fn reset(self: *IoBus) void {
        self.* = .{};
    }

    pub fn tick(self: *IoBus, dt: u32) void {
        if (self.timer_period == 0) return;
        self.timer_counter += dt;
        if (self.timer_counter >= self.timer_period) {
            self.timer_counter -= self.timer_period;
            self.irq_pending = true;
        }
    }

    pub fn readPort(self: *IoBus, addr: u16) u8 {
        const p: u8 = @truncate(addr);
        return switch (p) {
            0x13 => @truncate(self.acc_crc),
            0x15 => @truncate(self.acc_crc >> 8),
            0x16 => @truncate(self.irq_count),
            0x17 => @truncate(self.nmi_count),
            0x20 => blk: {
                const v = self.fifo[self.fifo_head & 63];
                self.fifo_head +%= 1;
                break :blk v;
            },
            else => self.ports[p],
        };
    }

    pub fn writePort(self: *IoBus, addr: u16, val: u8) void {
        const p: u8 = @truncate(addr);
        self.ports[p] = val;
        // Fold port write into deterministic FNV-1a I/O trace hash
        self.io_hash ^= (@as(u64, p) << 8) | @as(u64, val);
        self.io_hash *%= 1099511628211;

        switch (p) {
            0x10 => {
                // Set periodic timer interrupt interval in T-states (scaled by 4)
                self.timer_period = @as(u32, val) * 4;
                self.timer_counter = 0;
            },
            0x11 => {
                // Set data bus byte for IM0 opcode or IM2 vector offset
                self.irq_bus_byte = val;
            },
            0x12 => {
                // Software-triggered NMI
                if (val != 0) self.nmi_pending = true;
            },
            0x13 => {
                // Hardware CRC-16-CCITT accelerator port
                var crc = self.acc_crc ^ (@as(u16, val) << 8);
                for (0..8) |_| {
                    if ((crc & 0x8000) != 0) {
                        crc = (crc << 1) ^ 0x1021;
                    } else {
                        crc <<= 1;
                    }
                }
                self.acc_crc = crc;
            },
            0x14 => {
                // Software-triggered maskable INT
                if (val != 0) self.irq_pending = true;
            },
            0x15 => {
                // Reset CRC accumulator
                self.acc_crc = 0xFFFF;
            },
            0x20 => {
                // Push into virtual FIFO (used by OTIR/OUTI/INIR/INI tests)
                self.fifo[self.fifo_tail & 63] = val ^ 0x5A;
                self.fifo_tail +%= 1;
            },
            0x21 => {
                // Reset FIFO pointers
                self.fifo_head = 0;
                self.fifo_tail = 0;
            },
            else => {},
        }
    }
};

pub const Z80 = struct {
    // Primary 8-bit registers
    a: u8 = 0,
    f: u8 = 0,
    b: u8 = 0,
    c: u8 = 0,
    d: u8 = 0,
    e: u8 = 0,
    h: u8 = 0,
    l: u8 = 0,

    // Alternate (shadow) register bank
    a_: u8 = 0,
    f_: u8 = 0,
    b_: u8 = 0,
    c_: u8 = 0,
    d_: u8 = 0,
    e_: u8 = 0,
    h_: u8 = 0,
    l_: u8 = 0,

    // 16-bit index, stack, program counter, and internal MEMPTR (WZ)
    ix: u16 = 0,
    iy: u16 = 0,
    sp: u16 = 0xFFFF,
    pc: u16 = 0,
    wz: u16 = 0,

    // Interrupt vector page, memory refresh counter, interrupt state
    i: u8 = 0,
    r: u8 = 0,
    iff1: bool = false,
    iff2: bool = false,
    im: u2 = 0,
    halted: bool = false,
    ei_delay: bool = false,

    // Execution counters
    cycles: u64 = 0,
    instructions: u64 = 0,

    // 64KB flat address space and virtual I/O bus
    ram: [65536]u8 = @splat(0),
    io: IoBus = .{},

    pub fn reset(self: *Z80) void {
        self.a = 0;
        self.f = 0;
        self.b = 0;
        self.c = 0;
        self.d = 0;
        self.e = 0;
        self.h = 0;
        self.l = 0;
        self.a_ = 0;
        self.f_ = 0;
        self.b_ = 0;
        self.c_ = 0;
        self.d_ = 0;
        self.e_ = 0;
        self.h_ = 0;
        self.l_ = 0;
        self.ix = 0;
        self.iy = 0;
        self.sp = 0xFFFF;
        self.pc = 0;
        self.wz = 0;
        self.i = 0;
        self.r = 0;
        self.iff1 = false;
        self.iff2 = false;
        self.im = 0;
        self.halted = false;
        self.ei_delay = false;
        self.cycles = 0;
        self.instructions = 0;
        @memset(&self.ram, 0);
        self.io.reset();
    }

    // 16-bit register pair accessors
    pub inline fn af(self: *const Z80) u16 {
        return (@as(u16, self.a) << 8) | self.f;
    }
    pub inline fn setAF(self: *Z80, v: u16) void {
        self.a = @truncate(v >> 8);
        self.f = @truncate(v);
    }

    pub inline fn bc(self: *const Z80) u16 {
        return (@as(u16, self.b) << 8) | self.c;
    }
    pub inline fn setBC(self: *Z80, v: u16) void {
        self.b = @truncate(v >> 8);
        self.c = @truncate(v);
    }

    pub inline fn de(self: *const Z80) u16 {
        return (@as(u16, self.d) << 8) | self.e;
    }
    pub inline fn setDE(self: *Z80, v: u16) void {
        self.d = @truncate(v >> 8);
        self.e = @truncate(v);
    }

    pub inline fn hl(self: *const Z80) u16 {
        return (@as(u16, self.h) << 8) | self.l;
    }
    pub inline fn setHL(self: *Z80, v: u16) void {
        self.h = @truncate(v >> 8);
        self.l = @truncate(v);
    }

    pub inline fn incR(self: *Z80) void {
        self.r = (self.r & 0x80) | ((self.r +% 1) & 0x7F);
    }

    // Memory access
    pub inline fn read8(self: *const Z80, addr: u16) u8 {
        return self.ram[addr];
    }

    pub inline fn write8(self: *Z80, addr: u16, val: u8) void {
        self.ram[addr] = val;
    }

    pub inline fn read16(self: *const Z80, addr: u16) u16 {
        const lo: u16 = self.ram[addr];
        const hi: u16 = self.ram[addr +% 1];
        return (hi << 8) | lo;
    }

    pub inline fn write16(self: *Z80, addr: u16, val: u16) void {
        self.ram[addr] = @truncate(val);
        self.ram[addr +% 1] = @truncate(val >> 8);
    }

    pub inline fn fetch8(self: *Z80) u8 {
        const v = self.ram[self.pc];
        self.pc +%= 1;
        return v;
    }

    pub inline fn fetch16(self: *Z80) u16 {
        const lo: u16 = self.fetch8();
        const hi: u16 = self.fetch8();
        return (hi << 8) | lo;
    }

    pub inline fn push16(self: *Z80, val: u16) void {
        self.sp -%= 1;
        self.ram[self.sp] = @truncate(val >> 8);
        self.sp -%= 1;
        self.ram[self.sp] = @truncate(val);
    }

    pub inline fn pop16(self: *Z80) u16 {
        const lo: u16 = self.ram[self.sp];
        self.sp +%= 1;
        const hi: u16 = self.ram[self.sp];
        self.sp +%= 1;
        return (hi << 8) | lo;
    }

    /// Compute indexed effective address (IX + signed d) or (IY + signed d) and update WZ
    pub inline fn indexAddr(self: *Z80, base: u16, disp: u8) u16 {
        const sdisp: i8 = @bitCast(disp);
        const offset: u16 = @bitCast(@as(i16, sdisp));
        const ea = base +% offset;
        self.wz = ea;
        return ea;
    }

    /// Evaluate Z80 condition code (0=NZ, 1=Z, 2=NC, 3=C, 4=PO, 5=PE, 6=P, 7=M)
    pub inline fn cond(self: *const Z80, cc: u3) bool {
        return switch (cc) {
            0 => (self.f & FLAG_Z) == 0,
            1 => (self.f & FLAG_Z) != 0,
            2 => (self.f & FLAG_C) == 0,
            3 => (self.f & FLAG_C) != 0,
            4 => (self.f & FLAG_PV) == 0,
            5 => (self.f & FLAG_PV) != 0,
            6 => (self.f & FLAG_S) == 0,
            7 => (self.f & FLAG_S) != 0,
        };
    }

    pub fn hashState(self: *const Z80, hasher: *std.hash.Fnv1a_64) void {
        const regs = [_]u8{
            self.a,  self.f,  self.b,  self.c,  self.d,  self.e,  self.h,  self.l,
            self.a_, self.f_, self.b_, self.c_, self.d_, self.e_, self.h_, self.l_,
            self.i,  self.r,
            @truncate(self.ix), @truncate(self.ix >> 8),
            @truncate(self.iy), @truncate(self.iy >> 8),
            @truncate(self.sp), @truncate(self.sp >> 8),
            @truncate(self.pc), @truncate(self.pc >> 8),
            @intFromBool(self.iff1), @intFromBool(self.iff2), self.im, @intFromBool(self.halted),
        };
        hasher.update(&regs);
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, self.cycles, .little);
        hasher.update(&buf);
        std.mem.writeInt(u64, &buf, self.instructions, .little);
        hasher.update(&buf);
        std.mem.writeInt(u64, &buf, self.io.io_hash, .little);
        hasher.update(&buf);
        std.mem.writeInt(u32, buf[0..4], self.io.irq_count, .little);
        std.mem.writeInt(u32, buf[4..8], self.io.nmi_count, .little);
        hasher.update(&buf);
    }
};
