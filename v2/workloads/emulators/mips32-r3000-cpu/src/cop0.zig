pub const ExcCode = enum(u5) {
    int = 0,
    tlb_mod = 1,
    tlb_load = 2,
    tlb_store = 3,
    addr_error_load = 4,
    addr_error_store = 5,
    bus_error_inst = 6,
    bus_error_data = 7,
    syscall = 8,
    breakpoint = 9,
    reserved_inst = 10,
    cop_unusable = 11,
    overflow = 12,
};

pub const Cop0 = struct {
    regs: [32]u32 = @splat(0),
    exceptions_taken: u32 = 0,
    rfe_count: u32 = 0,

    pub const REG_INDEX: u5 = 0;
    pub const REG_RANDOM: u5 = 1;
    pub const REG_ENTRYLO: u5 = 2;
    pub const REG_CONTEXT: u5 = 4;
    pub const REG_BADVADDR: u5 = 8;
    pub const REG_ENTRYHI: u5 = 10;
    pub const REG_SR: u5 = 12;
    pub const REG_CAUSE: u5 = 13;
    pub const REG_EPC: u5 = 14;
    pub const REG_PRID: u5 = 15;

    pub const SR_IEC: u32 = 1 << 0;
    pub const SR_KUC: u32 = 1 << 1;
    pub const SR_IM_MASK: u32 = 0xFF << 8;
    pub const SR_ISC: u32 = 1 << 16;
    pub const SR_SWC: u32 = 1 << 17;
    pub const SR_BEV: u32 = 1 << 22;

    pub const CAUSE_BD: u32 = 1 << 31;

    pub fn reset(self: *Cop0) void {
        @memset(&self.regs, 0);
        // Boot defaults: BEV=0 (RAM vector 0x80000080 after BIOS setup), PRId = R3000A (0x230)
        self.regs[REG_SR] = 0x00000000;
        self.regs[REG_PRID] = 0x00000230;
        self.regs[REG_RANDOM] = 63;
        self.exceptions_taken = 0;
        self.rfe_count = 0;
    }

    pub inline fn isolateCache(self: *const Cop0) bool {
        return (self.regs[REG_SR] & SR_ISC) != 0;
    }

    pub inline fn interruptsEnabled(self: *const Cop0) bool {
        const sr = self.regs[REG_SR];
        const cause = self.regs[REG_CAUSE];
        return ((sr & SR_IEC) != 0) and ((sr & cause & SR_IM_MASK) != 0);
    }

    pub fn setHardwareIrq(self: *Cop0, line: u3, active: bool) void {
        const bit: u32 = @as(u32, 1) << (@as(u5, 10) + @as(u5, line));
        if (active) {
            self.regs[REG_CAUSE] |= bit;
        } else {
            self.regs[REG_CAUSE] &= ~bit;
        }
    }

    pub fn read(self: *const Cop0, reg: u5) u32 {
        return self.regs[reg];
    }

    pub fn write(self: *Cop0, reg: u5, val: u32) void {
        switch (reg) {
            REG_SR => {
                // Writable SR bits: mode/IE stack [5:0], IM [15:8], IsC/SwC [17:16], BEV [22], CU [31:28]
                const mask: u32 = 0xF043FF3F;
                self.regs[REG_SR] = (self.regs[REG_SR] & ~mask) | (val & mask);
            },
            REG_CAUSE => {
                // Only software interrupt pending bits IP[1:0] (bits 9:8) are writable
                const sw_mask: u32 = 0x00000300;
                self.regs[REG_CAUSE] = (self.regs[REG_CAUSE] & ~sw_mask) | (val & sw_mask);
            },
            REG_BADVADDR, REG_PRID, REG_EPC => {},
            else => self.regs[reg] = val,
        }
    }

    pub fn raiseException(
        self: *Cop0,
        code: ExcCode,
        bad_vaddr: ?u32,
        pc: u32,
        in_delay_slot: bool,
        ce: u2,
    ) u32 {
        self.exceptions_taken +%= 1;
        const sr = self.regs[REG_SR];
        // Push [3:0] -> [5:2], clear IEc/KUc (enter kernel mode with interrupts disabled)
        const mode_bits = (sr & 0x0F) << 2;
        self.regs[REG_SR] = (sr & ~@as(u32, 0x3F)) | mode_bits;

        var cause = self.regs[REG_CAUSE] & 0x0000FF00; // preserve IP[7:0]
        cause |= (@as(u32, @intFromEnum(code)) << 2);
        cause |= (@as(u32, ce) << 28);
        if (in_delay_slot) {
            cause |= CAUSE_BD;
            self.regs[REG_EPC] = pc -% 4;
        } else {
            self.regs[REG_EPC] = pc;
        }
        self.regs[REG_CAUSE] = cause;

        if (bad_vaddr) |va| {
            self.regs[REG_BADVADDR] = va;
        }

        return if ((self.regs[REG_SR] & SR_BEV) != 0) 0xBFC00180 else 0x80000080;
    }

    pub fn rfe(self: *Cop0) void {
        self.rfe_count +%= 1;
        const sr = self.regs[REG_SR];
        // Shift mode stack right by 2: bits [5:4] stay intact, [3:0] become old [5:2]
        const popped = (sr & 0x3C) >> 2;
        self.regs[REG_SR] = (sr & ~@as(u32, 0x0F)) | popped;
    }
};
