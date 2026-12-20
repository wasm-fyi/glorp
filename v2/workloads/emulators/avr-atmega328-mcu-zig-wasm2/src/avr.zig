const Timer0 = @import("timer0.zig").Timer0;

pub const FLASH_WORDS: usize = 16384; // 32KB
pub const SRAM_BYTES: usize = 2048; // 0x0100..0x08FF

pub const SREG_C: u8 = 0x01;
pub const SREG_Z: u8 = 0x02;
pub const SREG_N: u8 = 0x04;
pub const SREG_V: u8 = 0x08;
pub const SREG_S: u8 = 0x10;
pub const SREG_H: u8 = 0x20;
pub const SREG_T: u8 = 0x40;
pub const SREG_I: u8 = 0x80;

pub const AvrMcu = struct {
    flash: [FLASH_WORDS]u16 = @splat(0),
    regs: [32]u8 = @splat(0),
    sram: [SRAM_BYTES]u8 = @splat(0),
    io_ports: [12]u8 = @splat(0), // PINB..PORTD + general scratch
    sp: u16 = 0x08FF,
    sreg: u8 = 0,
    pc: u16 = 0,
    timer0: Timer0 = .{},
    cycles: u64 = 0,
    halted: bool = false,
    isr_count: u32 = 0,

    pub fn resetExecution(self: *AvrMcu) void {
        self.regs = @splat(0);
        self.sram = @splat(0);
        self.io_ports = @splat(0);
        self.sp = 0x08FF;
        self.sreg = 0;
        self.pc = 0;
        self.timer0.reset();
        self.cycles = 0;
        self.halted = false;
        self.isr_count = 0;
    }

    pub fn readIo(self: *const AvrMcu, io_addr: u8) u8 {
        return switch (io_addr) {
            0x03...0x0B => self.io_ports[io_addr - 0x03],
            0x15 => self.timer0.tifr0,
            0x24 => self.timer0.tccr0a,
            0x25 => self.timer0.tccr0b,
            0x26 => self.timer0.tcnt0,
            0x27 => self.timer0.ocr0a,
            0x28 => self.timer0.ocr0b,
            0x3D => @truncate(self.sp),
            0x3E => @truncate(self.sp >> 8),
            0x3F => self.sreg,
            else => 0,
        };
    }

    pub fn writeIo(self: *AvrMcu, io_addr: u8, val: u8) void {
        switch (io_addr) {
            0x03...0x0B => self.io_ports[io_addr - 0x03] = val,
            0x15 => self.timer0.tifr0 &= ~val, // write 1 to clear flags!
            0x24 => self.timer0.tccr0a = val,
            0x25 => self.timer0.tccr0b = val,
            0x26 => self.timer0.tcnt0 = val,
            0x27 => self.timer0.ocr0a = val,
            0x28 => self.timer0.ocr0b = val,
            0x3D => self.sp = (self.sp & 0xFF00) | @as(u16, val),
            0x3E => self.sp = (self.sp & 0x00FF) | (@as(u16, val) << 8),
            0x3F => self.sreg = val,
            else => {},
        }
    }

    pub fn readData(self: *const AvrMcu, addr: u16) u8 {
        if (addr < 0x0020) return self.regs[addr];
        if (addr < 0x0060) return self.readIo(@truncate(addr - 0x0020));
        if (addr == 0x006E) return self.timer0.timsk0;
        if (addr >= 0x0100 and addr < 0x0900) return self.sram[addr - 0x0100];
        return 0;
    }

    pub fn writeData(self: *AvrMcu, addr: u16, val: u8) void {
        if (addr < 0x0020) {
            self.regs[addr] = val;
        } else if (addr < 0x0060) {
            self.writeIo(@truncate(addr - 0x0020), val);
        } else if (addr == 0x006E) {
            self.timer0.timsk0 = val;
        } else if (addr >= 0x0100 and addr < 0x0900) {
            self.sram[addr - 0x0100] = val;
        }
    }

    fn pushByte(self: *AvrMcu, val: u8) void {
        self.writeData(self.sp, val);
        self.sp -%= 1;
    }

    fn popByte(self: *AvrMcu) u8 {
        self.sp +%= 1;
        return self.readData(self.sp);
    }

    fn pushPc(self: *AvrMcu, ret_pc: u16) void {
        self.pushByte(@truncate(ret_pc));
        self.pushByte(@truncate(ret_pc >> 8));
    }

    fn popPc(self: *AvrMcu) u16 {
        const hi: u16 = self.popByte();
        const lo: u16 = self.popByte();
        return (hi << 8) | lo;
    }

    inline fn getPtr16(self: *const AvrMcu, lo_reg: usize) u16 {
        return @as(u16, self.regs[lo_reg]) | (@as(u16, self.regs[lo_reg + 1]) << 8);
    }

    inline fn setPtr16(self: *AvrMcu, lo_reg: usize, val: u16) void {
        self.regs[lo_reg] = @truncate(val);
        self.regs[lo_reg + 1] = @truncate(val >> 8);
    }

    inline fn fetchFlash(self: *const AvrMcu, word_addr: u16) u16 {
        return self.flash[word_addr & 0x3FFF];
    }

    fn isTwoWord(op: u16) bool {
        if ((op & 0xFE0E) == 0x940C) return true; // JMP
        if ((op & 0xFE0E) == 0x940E) return true; // CALL
        if ((op & 0xFE0F) == 0x9000) return true; // LDS
        if ((op & 0xFE0F) == 0x9200) return true; // STS
        return false;
    }

    fn skipNext(self: *mut_ptr_type()) void {
        _ = self;
    }

    inline fn mut_ptr_type() type {
        return AvrMcu;
    }

    fn doSkip(self: *AvrMcu) u32 {
        const next_op = self.fetchFlash(self.pc);
        if (isTwoWord(next_op)) {
            self.pc +%= 2;
            return 2;
        } else {
            self.pc +%= 1;
            return 1;
        }
    }

    fn setFlagsLogic(self: *AvrMcu, r: u8) void {
        var f = self.sreg & ~(SREG_Z | SREG_N | SREG_V | SREG_S);
        if (r == 0) f |= SREG_Z;
        if ((r & 0x80) != 0) f |= SREG_N | SREG_S;
        self.sreg = f;
    }

    fn setFlagsAdd(self: *AvrMcu, rd: u8, rr: u8, r: u8) void {
        var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S | SREG_H);
        const h = ((rd & rr) | (rr & ~r) | (~r & rd)) & 0x08;
        const v = ((rd & rr & ~r) | (~rd & ~rr & r)) & 0x80;
        const c = ((rd & rr) | (rr & ~r) | (~r & rd)) & 0x80;
        const n = r & 0x80;
        if (h != 0) f |= SREG_H;
        if (v != 0) f |= SREG_V;
        if (c != 0) f |= SREG_C;
        if (n != 0) f |= SREG_N;
        if (r == 0) f |= SREG_Z;
        if ((n ^ v) != 0) f |= SREG_S;
        self.sreg = f;
    }

    fn setFlagsSub(self: *AvrMcu, rd: u8, rr: u8, r: u8, keep_z_if_zero: bool) void {
        const prev_z = self.sreg & SREG_Z;
        var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S | SREG_H);
        const h = ((~rd & rr) | (rr & r) | (r & ~rd)) & 0x08;
        const v = ((rd & ~rr & ~r) | (~rd & rr & r)) & 0x80;
        const c = ((~rd & rr) | (rr & r) | (r & ~rd)) & 0x80;
        const n = r & 0x80;
        if (h != 0) f |= SREG_H;
        if (v != 0) f |= SREG_V;
        if (c != 0) f |= SREG_C;
        if (n != 0) f |= SREG_N;
        if (r == 0) {
            if (!keep_z_if_zero or prev_z != 0) f |= SREG_Z;
        }
        if ((n ^ v) != 0) f |= SREG_S;
        self.sreg = f;
    }

    pub fn step(self: *AvrMcu) void {
        if (self.halted) return;

        // Dispatch pending Timer0 interrupt if global interrupts enabled
        if ((self.sreg & SREG_I) != 0) {
            if (self.timer0.pendingInterruptVector()) |vec| {
                self.sreg &= ~SREG_I;
                self.pushPc(self.pc);
                self.pc = vec;
                self.isr_count +%= 1;
                self.cycles +%= 4;
                self.timer0.tick(4);
                return;
            }
        }

        const op = self.fetchFlash(self.pc);
        self.pc +%= 1;
        var cyc: u32 = 1;

        const d5: usize = @intCast((op >> 4) & 0x1F);
        const r5: usize = @intCast(((op >> 5) & 0x10) | (op & 0x0F));
        const d4: usize = @intCast(16 + ((op >> 4) & 0x0F));
        const k8: u8 = @truncate(((op >> 4) & 0xF0) | (op & 0x0F));

        if (op == 0x0000) {
            // NOP
        } else if (op == 0x9598) {
            // BREAK
            self.halted = true;
        } else if ((op & 0xFF00) == 0x0100) {
            // MOVW Rd+1:Rd, Rr+1:Rr
            const wd: usize = @intCast(((op >> 4) & 0x0F) << 1);
            const wr: usize = @intCast((op & 0x0F) << 1);
            self.regs[wd] = self.regs[wr];
            self.regs[wd + 1] = self.regs[wr + 1];
        } else if ((op & 0xFC00) == 0x0C00) {
            // ADD Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            const res = a +% b;
            self.regs[d5] = res;
            self.setFlagsAdd(a, b, res);
        } else if ((op & 0xFC00) == 0x1C00) {
            // ADC Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            const cin: u8 = if ((self.sreg & SREG_C) != 0) 1 else 0;
            const res = a +% b +% cin;
            self.regs[d5] = res;
            self.setFlagsAdd(a, b, res);
        } else if ((op & 0xFC00) == 0x1800) {
            // SUB Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            const res = a -% b;
            self.regs[d5] = res;
            self.setFlagsSub(a, b, res, false);
        } else if ((op & 0xFC00) == 0x0800) {
            // SBC Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            const cin: u8 = if ((self.sreg & SREG_C) != 0) 1 else 0;
            const res = a -% b -% cin;
            self.regs[d5] = res;
            self.setFlagsSub(a, b, res, true);
        } else if ((op & 0xFC00) == 0x1400) {
            // CP Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            self.setFlagsSub(a, b, a -% b, false);
        } else if ((op & 0xFC00) == 0x0400) {
            // CPC Rd, Rr
            const a = self.regs[d5];
            const b = self.regs[r5];
            const cin: u8 = if ((self.sreg & SREG_C) != 0) 1 else 0;
            self.setFlagsSub(a, b, a -% b -% cin, true);
        } else if ((op & 0xFC00) == 0x1000) {
            // CPSE Rd, Rr
            if (self.regs[d5] == self.regs[r5]) {
                cyc += self.doSkip();
            }
        } else if ((op & 0xFC00) == 0x2000) {
            // AND Rd, Rr
            const res = self.regs[d5] & self.regs[r5];
            self.regs[d5] = res;
            self.setFlagsLogic(res);
        } else if ((op & 0xFC00) == 0x2400) {
            // EOR Rd, Rr
            const res = self.regs[d5] ^ self.regs[r5];
            self.regs[d5] = res;
            self.setFlagsLogic(res);
        } else if ((op & 0xFC00) == 0x2800) {
            // OR Rd, Rr
            const res = self.regs[d5] | self.regs[r5];
            self.regs[d5] = res;
            self.setFlagsLogic(res);
        } else if ((op & 0xFC00) == 0x2C00) {
            // MOV Rd, Rr
            self.regs[d5] = self.regs[r5];
        } else if ((op & 0xF000) == 0x3000) {
            // CPI Rd, K
            const a = self.regs[d4];
            self.setFlagsSub(a, k8, a -% k8, false);
        } else if ((op & 0xF000) == 0x4000) {
            // SBCI Rd, K
            const a = self.regs[d4];
            const cin: u8 = if ((self.sreg & SREG_C) != 0) 1 else 0;
            const res = a -% k8 -% cin;
            self.regs[d4] = res;
            self.setFlagsSub(a, k8, res, true);
        } else if ((op & 0xF000) == 0x5000) {
            // SUBI Rd, K
            const a = self.regs[d4];
            const res = a -% k8;
            self.regs[d4] = res;
            self.setFlagsSub(a, k8, res, false);
        } else if ((op & 0xF000) == 0x6000) {
            // ORI Rd, K
            const res = self.regs[d4] | k8;
            self.regs[d4] = res;
            self.setFlagsLogic(res);
        } else if ((op & 0xF000) == 0x7000) {
            // ANDI Rd, K
            const res = self.regs[d4] & k8;
            self.regs[d4] = res;
            self.setFlagsLogic(res);
        } else if ((op & 0xF000) == 0xE000) {
            // LDI Rd, K
            self.regs[d4] = k8;
        } else if ((op & 0xFC00) == 0x9C00) {
            // MUL Rd, Rr
            const prod: u16 = @as(u16, self.regs[d5]) *% @as(u16, self.regs[r5]);
            self.regs[0] = @truncate(prod);
            self.regs[1] = @truncate(prod >> 8);
            self.sreg &= ~(SREG_C | SREG_Z);
            if ((prod & 0x8000) != 0) self.sreg |= SREG_C;
            if (prod == 0) self.sreg |= SREG_Z;
            cyc = 2;
        } else if ((op & 0xFF00) == 0x9600) {
            // ADIW Rdl, K6
            const reg_lo: usize = 24 + (@as(usize, (op >> 4) & 0x03) << 1);
            const k6: u16 = ((op >> 2) & 0x30) | (op & 0x0F);
            const old = self.getPtr16(reg_lo);
            const res = old +% k6;
            self.setPtr16(reg_lo, res);
            var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S);
            const v = (~old & res) & 0x8000;
            const c = (old & ~res) & 0x8000;
            const n = res & 0x8000;
            if (v != 0) f |= SREG_V;
            if (c != 0) f |= SREG_C;
            if (n != 0) f |= SREG_N;
            if (res == 0) f |= SREG_Z;
            if ((n ^ v) != 0) f |= SREG_S;
            self.sreg = f;
            cyc = 2;
        } else if ((op & 0xFF00) == 0x9700) {
            // SBIW Rdl, K6
            const reg_lo: usize = 24 + (@as(usize, (op >> 4) & 0x03) << 1);
            const k6: u16 = ((op >> 2) & 0x30) | (op & 0x0F);
            const old = self.getPtr16(reg_lo);
            const res = old -% k6;
            self.setPtr16(reg_lo, res);
            var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S);
            const v = (old & ~res) & 0x8000;
            const c = (~old & res) & 0x8000;
            const n = res & 0x8000;
            if (v != 0) f |= SREG_V;
            if (c != 0) f |= SREG_C;
            if (n != 0) f |= SREG_N;
            if (res == 0) f |= SREG_Z;
            if ((n ^ v) != 0) f |= SREG_S;
            self.sreg = f;
            cyc = 2;
        } else if ((op & 0xFE0E) == 0x940C) {
            // JMP k (2-word)
            const target = self.fetchFlash(self.pc);
            self.pc = target;
            cyc = 3;
        } else if ((op & 0xFE0E) == 0x940E) {
            // CALL k (2-word)
            const target = self.fetchFlash(self.pc);
            self.pushPc(self.pc +% 1);
            self.pc = target;
            cyc = 4;
        } else if (op == 0x9409) {
            // IJMP
            self.pc = self.getPtr16(30);
            cyc = 2;
        } else if (op == 0x9509) {
            // ICALL
            self.pushPc(self.pc);
            self.pc = self.getPtr16(30);
            cyc = 3;
        } else if (op == 0x9508) {
            // RET
            self.pc = self.popPc();
            cyc = 4;
        } else if (op == 0x9518) {
            // RETI
            self.pc = self.popPc();
            self.sreg |= SREG_I;
            cyc = 4;
        } else if ((op & 0xF000) == 0xC000) {
            // RJMP k12
            const raw: i16 = @bitCast(@as(u16, op & 0x0FFF));
            const off: i16 = (raw << 4) >> 4;
            const ipc: i32 = @as(i32, self.pc) + @as(i32, off);
            self.pc = @truncate(@as(u32, @bitCast(ipc)));
            cyc = 2;
        } else if ((op & 0xF000) == 0xD000) {
            // RCALL k12
            const raw: i16 = @bitCast(@as(u16, op & 0x0FFF));
            const off: i16 = (raw << 4) >> 4;
            self.pushPc(self.pc);
            const ipc: i32 = @as(i32, self.pc) + @as(i32, off);
            self.pc = @truncate(@as(u32, @bitCast(ipc)));
            cyc = 3;
        } else if ((op & 0xF800) == 0xF000 or (op & 0xF800) == 0xF400) {
            // BRBS / BRBC s, k7
            const bit_idx: u3 = @truncate(op & 0x07);
            const want_set = (op & 0x0400) == 0;
            const is_set = ((self.sreg >> bit_idx) & 1) != 0;
            if (is_set == want_set) {
                const raw7: i8 = @bitCast(@as(u8, @truncate((op >> 3) & 0x7F)));
                const off: i8 = (raw7 << 1) >> 1;
                const ipc: i32 = @as(i32, self.pc) + @as(i32, off);
                self.pc = @truncate(@as(u32, @bitCast(ipc)));
                cyc = 2;
            }
        } else if ((op & 0xFF0F) == 0x9408) {
            // BSET / BCLR
            const bit_idx: u3 = @truncate((op >> 4) & 0x07);
            if ((op & 0x0080) == 0) {
                self.sreg |= (@as(u8, 1) << bit_idx);
            } else {
                self.sreg &= ~(@as(u8, 1) << bit_idx);
            }
        } else if ((op & 0xFE0F) == 0x9000) {
            // LDS Rd, k16 (2-word)
            const addr = self.fetchFlash(self.pc);
            self.pc +%= 1;
            self.regs[d5] = self.readData(addr);
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x9200) {
            // STS k16, Rr (2-word)
            const addr = self.fetchFlash(self.pc);
            self.pc +%= 1;
            self.writeData(addr, self.regs[d5]);
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x920F) {
            // PUSH Rr
            self.pushByte(self.regs[d5]);
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x900F) {
            // POP Rd
            self.regs[d5] = self.popByte();
            cyc = 2;
        } else if ((op & 0xF800) == 0xB000) {
            // IN Rd, A
            const io_a: u8 = @truncate(((op >> 5) & 0x30) | (op & 0x0F));
            self.regs[d5] = self.readIo(io_a);
        } else if ((op & 0xF800) == 0xB800) {
            // OUT A, Rr
            const io_a: u8 = @truncate(((op >> 5) & 0x30) | (op & 0x0F));
            self.writeIo(io_a, self.regs[d5]);
        } else if ((op & 0xFF00) == 0x9A00 or (op & 0xFF00) == 0x9800) {
            // SBI / CBI A, b
            const io_a: u8 = @truncate((op >> 3) & 0x1F);
            const bit: u3 = @truncate(op & 0x07);
            const cur = self.readIo(io_a);
            if ((op & 0x0200) != 0) {
                self.writeIo(io_a, cur | (@as(u8, 1) << bit));
            } else {
                self.writeIo(io_a, cur & ~(@as(u8, 1) << bit));
            }
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x9004 or (op & 0xFE0F) == 0x9005) {
            // LPM Rd, Z / LPM Rd, Z+
            const z = self.getPtr16(30);
            const w = self.fetchFlash(z >> 1);
            self.regs[d5] = if ((z & 1) == 0) @truncate(w) else @truncate(w >> 8);
            if ((op & 1) != 0) self.setPtr16(30, z +% 1);
            cyc = 3;
        } else if ((op & 0xD200) == 0x8000) {
            // LDD / STD (Z+q / Y+q, including q=0)
            const q: u16 = ((op >> 8) & 0x20) | ((op >> 7) & 0x18) | (op & 0x07);
            const base = if ((op & 0x0008) != 0) self.getPtr16(28) else self.getPtr16(30);
            const addr = base +% q;
            if ((op & 0x0200) == 0) {
                self.regs[d5] = self.readData(addr);
            } else {
                self.writeData(addr, self.regs[d5]);
            }
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x900C or (op & 0xFE0F) == 0x900D or (op & 0xFE0F) == 0x900E) {
            // LD Rd, X / X+ / -X
            var x = self.getPtr16(26);
            if ((op & 0x000F) == 0x000E) x -%= 1;
            self.regs[d5] = self.readData(x);
            if ((op & 0x000F) == 0x000D) x +%= 1;
            self.setPtr16(26, x);
            cyc = 2;
        } else if ((op & 0xFE0F) == 0x920C or (op & 0xFE0F) == 0x920D or (op & 0xFE0F) == 0x920E) {
            // ST X / X+ / -X, Rr
            var x = self.getPtr16(26);
            if ((op & 0x000F) == 0x000E) x -%= 1;
            self.writeData(x, self.regs[d5]);
            if ((op & 0x000F) == 0x000D) x +%= 1;
            self.setPtr16(26, x);
            cyc = 2;
        } else if ((op & 0xFC00) == 0x9400 and (op & 0x0200) == 0) {
            // Single-reg ALU: COM, NEG, SWAP, INC, ASR, LSR, ROR, DEC
            const v = self.regs[d5];
            switch (op & 0x000F) {
                0x00 => { // COM
                    const res = ~v;
                    self.regs[d5] = res;
                    self.setFlagsLogic(res);
                    self.sreg |= SREG_C;
                },
                0x01 => { // NEG
                    const res = 0 -% v;
                    self.regs[d5] = res;
                    self.setFlagsSub(0, v, res, false);
                },
                0x02 => { // SWAP
                    self.regs[d5] = (v >> 4) | (v << 4);
                },
                0x03 => { // INC
                    const res = v +% 1;
                    self.regs[d5] = res;
                    var f = self.sreg & ~(SREG_Z | SREG_N | SREG_V | SREG_S);
                    if (res == 0) f |= SREG_Z;
                    if ((res & 0x80) != 0) f |= SREG_N;
                    if (v == 0x7F) f |= SREG_V;
                    if (((f & SREG_N) != 0) != ((f & SREG_V) != 0)) f |= SREG_S;
                    self.sreg = f;
                },
                0x05 => { // ASR
                    const res = (v >> 1) | (v & 0x80);
                    self.regs[d5] = res;
                    var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S);
                    if ((v & 1) != 0) f |= SREG_C;
                    if (res == 0) f |= SREG_Z;
                    if ((res & 0x80) != 0) f |= SREG_N;
                    if (((f & SREG_N) != 0) != ((f & SREG_C) != 0)) f |= SREG_V | SREG_S;
                    self.sreg = f;
                },
                0x06 => { // LSR
                    const res = v >> 1;
                    self.regs[d5] = res;
                    var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S);
                    if ((v & 1) != 0) f |= SREG_C | SREG_V | SREG_S;
                    if (res == 0) f |= SREG_Z;
                    self.sreg = f;
                },
                0x07 => { // ROR
                    const cin: u8 = if ((self.sreg & SREG_C) != 0) 0x80 else 0;
                    const res = (v >> 1) | cin;
                    self.regs[d5] = res;
                    var f = self.sreg & ~(SREG_C | SREG_Z | SREG_N | SREG_V | SREG_S);
                    if ((v & 1) != 0) f |= SREG_C;
                    if (res == 0) f |= SREG_Z;
                    if ((res & 0x80) != 0) f |= SREG_N;
                    if (((f & SREG_N) != 0) != ((f & SREG_C) != 0)) f |= SREG_V | SREG_S;
                    self.sreg = f;
                },
                0x0A => { // DEC
                    const res = v -% 1;
                    self.regs[d5] = res;
                    var f = self.sreg & ~(SREG_Z | SREG_N | SREG_V | SREG_S);
                    if (res == 0) f |= SREG_Z;
                    if ((res & 0x80) != 0) f |= SREG_N;
                    if (v == 0x80) f |= SREG_V;
                    if (((f & SREG_N) != 0) != ((f & SREG_V) != 0)) f |= SREG_S;
                    self.sreg = f;
                },
                else => {},
            }
        } else if ((op & 0xFC00) == 0xFC00) {
            // SBRC / SBRS Rr, b
            const bit: u3 = @truncate(op & 0x07);
            const is_set = ((self.regs[d5] >> bit) & 1) != 0;
            const want_set = (op & 0x0200) != 0;
            if (is_set == want_set) {
                cyc += self.doSkip();
            }
        }

        self.cycles +%= cyc;
        self.timer0.tick(cyc);
    }
};
