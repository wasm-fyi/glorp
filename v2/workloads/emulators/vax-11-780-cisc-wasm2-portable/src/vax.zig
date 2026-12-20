const std = @import("std");

pub const RAM_SIZE: usize = 512 * 1024;
pub const RAM_MASK: u32 = RAM_SIZE - 1;

pub const REG_R0: u4 = 0;
pub const REG_R1: u4 = 1;
pub const REG_R2: u4 = 2;
pub const REG_R3: u4 = 3;
pub const REG_R4: u4 = 4;
pub const REG_R5: u4 = 5;
pub const REG_R6: u4 = 6;
pub const REG_R7: u4 = 7;
pub const REG_R8: u4 = 8;
pub const REG_R9: u4 = 9;
pub const REG_R10: u4 = 10;
pub const REG_R11: u4 = 11;
pub const REG_AP: u4 = 12;
pub const REG_FP: u4 = 13;
pub const REG_SP: u4 = 14;
pub const REG_PC: u4 = 15;

// PSL Condition Code and Trap Enable bit positions
pub const PSL_C: u32 = 1 << 0;
pub const PSL_V: u32 = 1 << 1;
pub const PSL_Z: u32 = 1 << 2;
pub const PSL_N: u32 = 1 << 3;
pub const PSL_T: u32 = 1 << 4;
pub const PSL_IV: u32 = 1 << 5;
pub const PSL_FU: u32 = 1 << 6;
pub const PSL_DV: u32 = 1 << 7;
pub const PSL_CC_MASK: u32 = PSL_N | PSL_Z | PSL_V | PSL_C;

pub const Fault = error{
    ReservedOperand,
    ReservedAddressing,
    IntegerDivideByZero,
    MemoryBounds,
    IllegalInstruction,
    StackCorruption,
};

pub const VaxCpu = struct {
    r: [16]u32,
    psl: u32,
    ram: []u8,
    halted: bool,
    faulted: bool,
    fault_code: u32,

    // Architectural telemetry counters
    insn_count: u64,
    spec_count: u64,
    indexed_spec_count: u64,
    calls_count: u64,
    ret_count: u64,
    insque_count: u64,
    remque_count: u64,
    poly_count: u64,
    string_count: u64,

    pub fn init(ram: []u8, start_pc: u32, stack_top: u32) VaxCpu {
        var regs: [16]u32 = @splat(0);
        regs[REG_SP] = stack_top;
        regs[REG_FP] = stack_top;
        regs[REG_AP] = stack_top;
        regs[REG_PC] = start_pc;
        return .{
            .r = regs,
            .psl = 0,
            .ram = ram,
            .halted = false,
            .faulted = false,
            .fault_code = 0,
            .insn_count = 0,
            .spec_count = 0,
            .indexed_spec_count = 0,
            .calls_count = 0,
            .ret_count = 0,
            .insque_count = 0,
            .remque_count = 0,
            .poly_count = 0,
            .string_count = 0,
        };
    }

    pub inline fn setNZ(self: *VaxCpu, val: u32, preserve_c: bool) void {
        const c = if (preserve_c) (self.psl & PSL_C) else 0;
        var flags: u32 = c;
        if (val == 0) flags |= PSL_Z;
        if ((val & 0x8000_0000) != 0) flags |= PSL_N;
        self.psl = (self.psl & ~PSL_CC_MASK) | flags;
    }

    pub inline fn setNZ16(self: *VaxCpu, val: u16, preserve_c: bool) void {
        const c = if (preserve_c) (self.psl & PSL_C) else 0;
        var flags: u32 = c;
        if (val == 0) flags |= PSL_Z;
        if ((val & 0x8000) != 0) flags |= PSL_N;
        self.psl = (self.psl & ~PSL_CC_MASK) | flags;
    }

    pub inline fn setNZ8(self: *VaxCpu, val: u8, preserve_c: bool) void {
        const c = if (preserve_c) (self.psl & PSL_C) else 0;
        var flags: u32 = c;
        if (val == 0) flags |= PSL_Z;
        if ((val & 0x80) != 0) flags |= PSL_N;
        self.psl = (self.psl & ~PSL_CC_MASK) | flags;
    }

    pub inline fn setNZVC(self: *VaxCpu, n: bool, z: bool, v: bool, c: bool) void {
        var flags: u32 = 0;
        if (n) flags |= PSL_N;
        if (z) flags |= PSL_Z;
        if (v) flags |= PSL_V;
        if (c) flags |= PSL_C;
        self.psl = (self.psl & ~PSL_CC_MASK) | flags;
    }

    pub inline fn condN(self: *const VaxCpu) bool {
        return (self.psl & PSL_N) != 0;
    }
    pub inline fn condZ(self: *const VaxCpu) bool {
        return (self.psl & PSL_Z) != 0;
    }
    pub inline fn condV(self: *const VaxCpu) bool {
        return (self.psl & PSL_V) != 0;
    }
    pub inline fn condC(self: *const VaxCpu) bool {
        return (self.psl & PSL_C) != 0;
    }

    pub inline fn read8(self: *const VaxCpu, addr: u32) Fault!u8 {
        if (addr >= self.ram.len) return Fault.MemoryBounds;
        return self.ram[addr];
    }

    pub inline fn read16(self: *const VaxCpu, addr: u32) Fault!u16 {
        if (@as(u64, addr) + 2 > self.ram.len) return Fault.MemoryBounds;
        return std.mem.readInt(u16, self.ram[addr..][0..2], .little);
    }

    pub inline fn read32(self: *const VaxCpu, addr: u32) Fault!u32 {
        if (@as(u64, addr) + 4 > self.ram.len) return Fault.MemoryBounds;
        return std.mem.readInt(u32, self.ram[addr..][0..4], .little);
    }

    pub inline fn read64(self: *const VaxCpu, addr: u32) Fault!u64 {
        if (@as(u64, addr) + 8 > self.ram.len) return Fault.MemoryBounds;
        return std.mem.readInt(u64, self.ram[addr..][0..8], .little);
    }

    pub inline fn write8(self: *VaxCpu, addr: u32, val: u8) Fault!void {
        if (addr >= self.ram.len) return Fault.MemoryBounds;
        self.ram[addr] = val;
    }

    pub inline fn write16(self: *VaxCpu, addr: u32, val: u16) Fault!void {
        if (@as(u64, addr) + 2 > self.ram.len) return Fault.MemoryBounds;
        std.mem.writeInt(u16, self.ram[addr..][0..2], val, .little);
    }

    pub inline fn write32(self: *VaxCpu, addr: u32, val: u32) Fault!void {
        if (@as(u64, addr) + 4 > self.ram.len) return Fault.MemoryBounds;
        std.mem.writeInt(u32, self.ram[addr..][0..4], val, .little);
    }

    pub inline fn write64(self: *VaxCpu, addr: u32, val: u64) Fault!void {
        if (@as(u64, addr) + 8 > self.ram.len) return Fault.MemoryBounds;
        std.mem.writeInt(u64, self.ram[addr..][0..8], val, .little);
    }

    pub inline fn fetch8(self: *VaxCpu) Fault!u8 {
        const b = try self.read8(self.r[REG_PC]);
        self.r[REG_PC] +%= 1;
        return b;
    }

    pub inline fn fetch16(self: *VaxCpu) Fault!u16 {
        const w = try self.read16(self.r[REG_PC]);
        self.r[REG_PC] +%= 2;
        return w;
    }

    pub inline fn fetch32(self: *VaxCpu) Fault!u32 {
        const l = try self.read32(self.r[REG_PC]);
        self.r[REG_PC] +%= 4;
        return l;
    }

    pub inline fn fetch64(self: *VaxCpu) Fault!u64 {
        const q = try self.read64(self.r[REG_PC]);
        self.r[REG_PC] +%= 8;
        return q;
    }

    pub inline fn push32(self: *VaxCpu, val: u32) Fault!void {
        self.r[REG_SP] -%= 4;
        try self.write32(self.r[REG_SP], val);
    }

    pub inline fn pop32(self: *VaxCpu) Fault!u32 {
        const v = try self.read32(self.r[REG_SP]);
        self.r[REG_SP] +%= 4;
        return v;
    }
};
