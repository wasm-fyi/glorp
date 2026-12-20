const Z80 = @import("cpu.zig").Z80;

pub const FixupKind = enum { abs16, rel8 };

pub const Fixup = struct {
    patch_addr: u16,
    label_id: u16,
    kind: FixupKind,
};

/// Lightweight in-memory Z80 assembler with labels and absolute/relative fixups.
pub const Asm = struct {
    mem: *[65536]u8,
    pc: u16,
    labels: [128]u16 = @splat(0),
    label_defined: [128]bool = @splat(false),
    next_label: u16 = 0,
    fixups: [256]Fixup = undefined,
    fixup_count: usize = 0,

    pub fn init(z: *Z80, origin: u16) Asm {
        return .{ .mem = &z.ram, .pc = origin };
    }

    pub fn org(self: *Asm, addr: u16) void {
        self.pc = addr;
    }

    pub fn newLabel(self: *Asm) u16 {
        const id = self.next_label;
        self.next_label += 1;
        return id;
    }

    pub fn bind(self: *Asm, id: u16) void {
        self.labels[id] = self.pc;
        self.label_defined[id] = true;
    }

    pub fn resolve(self: *Asm) void {
        for (0..self.fixup_count) |i| {
            const fx = self.fixups[i];
            const target = self.labels[fx.label_id];
            switch (fx.kind) {
                .abs16 => {
                    self.mem[fx.patch_addr] = @truncate(target);
                    self.mem[fx.patch_addr +% 1] = @truncate(target >> 8);
                },
                .rel8 => {
                    const next_pc: i32 = @as(i32, fx.patch_addr) + 1;
                    const delta: i32 = @as(i32, target) - next_pc;
                    const rel: i8 = @intCast(delta);
                    self.mem[fx.patch_addr] = @bitCast(rel);
                },
            }
        }
        self.fixup_count = 0;
    }

    pub fn b(self: *Asm, byte: u8) void {
        self.mem[self.pc] = byte;
        self.pc +%= 1;
    }

    pub fn w(self: *Asm, word: u16) void {
        self.b(@truncate(word));
        self.b(@truncate(word >> 8));
    }

    pub fn bytes(self: *Asm, slice: []const u8) void {
        for (slice) |x| self.b(x);
    }

    fn ref16(self: *Asm, label: u16) void {
        self.fixups[self.fixup_count] = .{ .patch_addr = self.pc, .label_id = label, .kind = .abs16 };
        self.fixup_count += 1;
        self.w(0);
    }

    fn refRel8(self: *Asm, label: u16) void {
        self.fixups[self.fixup_count] = .{ .patch_addr = self.pc, .label_id = label, .kind = .rel8 };
        self.fixup_count += 1;
        self.b(0);
    }

    // Core instructions
    pub fn nop(self: *Asm) void { self.b(0x00); }
    pub fn halt(self: *Asm) void { self.b(0x76); }
    pub fn di(self: *Asm) void { self.b(0xF3); }
    pub fn ei(self: *Asm) void { self.b(0xFB); }
    pub fn exAf(self: *Asm) void { self.b(0x08); }
    pub fn exx(self: *Asm) void { self.b(0xD9); }
    pub fn exDeHl(self: *Asm) void { self.b(0xEB); }
    pub fn daa(self: *Asm) void { self.b(0x27); }
    pub fn cpl(self: *Asm) void { self.b(0x2F); }
    pub fn scf(self: *Asm) void { self.b(0x37); }
    pub fn ccf(self: *Asm) void { self.b(0x3F); }
    pub fn rlca(self: *Asm) void { self.b(0x07); }
    pub fn rrca(self: *Asm) void { self.b(0x0F); }
    pub fn rla(self: *Asm) void { self.b(0x17); }
    pub fn rra(self: *Asm) void { self.b(0x1F); }
    pub fn ret(self: *Asm) void { self.b(0xC9); }
    pub fn retZ(self: *Asm) void { self.b(0xC8); }
    pub fn retNZ(self: *Asm) void { self.b(0xC0); }
    pub fn retC(self: *Asm) void { self.b(0xD8); }
    pub fn retNC(self: *Asm) void { self.b(0xD0); }

    // 16-bit loads & stack
    pub fn ldBC(self: *Asm, nn: u16) void { self.b(0x01); self.w(nn); }
    pub fn ldDE(self: *Asm, nn: u16) void { self.b(0x11); self.w(nn); }
    pub fn ldHL(self: *Asm, nn: u16) void { self.b(0x21); self.w(nn); }
    pub fn ldSP(self: *Asm, nn: u16) void { self.b(0x31); self.w(nn); }
    pub fn ldIX(self: *Asm, nn: u16) void { self.b(0xDD); self.b(0x21); self.w(nn); }
    pub fn ldIY(self: *Asm, nn: u16) void { self.b(0xFD); self.b(0x21); self.w(nn); }
    pub fn ldHLlbl(self: *Asm, lbl: u16) void { self.b(0x21); self.ref16(lbl); }

    pub fn pushBC(self: *Asm) void { self.b(0xC5); }
    pub fn pushDE(self: *Asm) void { self.b(0xD5); }
    pub fn pushHL(self: *Asm) void { self.b(0xE5); }
    pub fn pushAF(self: *Asm) void { self.b(0xF5); }
    pub fn pushIX(self: *Asm) void { self.b(0xDD); self.b(0xE5); }
    pub fn pushIY(self: *Asm) void { self.b(0xFD); self.b(0xE5); }
    pub fn popBC(self: *Asm) void { self.b(0xC1); }
    pub fn popDE(self: *Asm) void { self.b(0xD1); }
    pub fn popHL(self: *Asm) void { self.b(0xE1); }
    pub fn popAF(self: *Asm) void { self.b(0xF1); }
    pub fn popIX(self: *Asm) void { self.b(0xDD); self.b(0xE1); }
    pub fn popIY(self: *Asm) void { self.b(0xFD); self.b(0xE1); }

    // 8-bit immediate loads
    pub fn ldA(self: *Asm, n: u8) void { self.b(0x3E); self.b(n); }
    pub fn ldB(self: *Asm, n: u8) void { self.b(0x06); self.b(n); }
    pub fn ldC(self: *Asm, n: u8) void { self.b(0x0E); self.b(n); }
    pub fn ldD(self: *Asm, n: u8) void { self.b(0x16); self.b(n); }
    pub fn ldE(self: *Asm, n: u8) void { self.b(0x1E); self.b(n); }
    pub fn ldH(self: *Asm, n: u8) void { self.b(0x26); self.b(n); }
    pub fn ldL(self: *Asm, n: u8) void { self.b(0x2E); self.b(n); }

    // Branches & calls
    pub fn jp(self: *Asm, lbl: u16) void { self.b(0xC3); self.ref16(lbl); }
    pub fn jpZ(self: *Asm, lbl: u16) void { self.b(0xCA); self.ref16(lbl); }
    pub fn jpNZ(self: *Asm, lbl: u16) void { self.b(0xC2); self.ref16(lbl); }
    pub fn jpC(self: *Asm, lbl: u16) void { self.b(0xDA); self.ref16(lbl); }
    pub fn jpNC(self: *Asm, lbl: u16) void { self.b(0xD2); self.ref16(lbl); }
    pub fn call(self: *Asm, lbl: u16) void { self.b(0xCD); self.ref16(lbl); }
    pub fn jr(self: *Asm, lbl: u16) void { self.b(0x18); self.refRel8(lbl); }
    pub fn jrNZ(self: *Asm, lbl: u16) void { self.b(0x20); self.refRel8(lbl); }
    pub fn jrZ(self: *Asm, lbl: u16) void { self.b(0x28); self.refRel8(lbl); }
    pub fn jrNC(self: *Asm, lbl: u16) void { self.b(0x30); self.refRel8(lbl); }
    pub fn jrC(self: *Asm, lbl: u16) void { self.b(0x38); self.refRel8(lbl); }
    pub fn djnz(self: *Asm, lbl: u16) void { self.b(0x10); self.refRel8(lbl); }

    // ED-prefixed block, I/O, interrupt & arithmetic instructions
    pub fn ldi(self: *Asm) void { self.b(0xED); self.b(0xA0); }
    pub fn ldd(self: *Asm) void { self.b(0xED); self.b(0xA8); }
    pub fn ldir(self: *Asm) void { self.b(0xED); self.b(0xB0); }
    pub fn lddr(self: *Asm) void { self.b(0xED); self.b(0xB8); }
    pub fn cpi(self: *Asm) void { self.b(0xED); self.b(0xA1); }
    pub fn cpd(self: *Asm) void { self.b(0xED); self.b(0xA9); }
    pub fn cpir(self: *Asm) void { self.b(0xED); self.b(0xB1); }
    pub fn cpdr(self: *Asm) void { self.b(0xED); self.b(0xB9); }
    pub fn inir(self: *Asm) void { self.b(0xED); self.b(0xB2); }
    pub fn otir(self: *Asm) void { self.b(0xED); self.b(0xB3); }
    pub fn neg(self: *Asm) void { self.b(0xED); self.b(0x44); }
    pub fn retn(self: *Asm) void { self.b(0xED); self.b(0x45); }
    pub fn reti(self: *Asm) void { self.b(0xED); self.b(0x4D); }
    pub fn im0(self: *Asm) void { self.b(0xED); self.b(0x46); }
    pub fn im1(self: *Asm) void { self.b(0xED); self.b(0x56); }
    pub fn im2(self: *Asm) void { self.b(0xED); self.b(0x5E); }
    pub fn ldIA(self: *Asm) void { self.b(0xED); self.b(0x47); }
    pub fn ldAI(self: *Asm) void { self.b(0xED); self.b(0x57); }
    pub fn rrd(self: *Asm) void { self.b(0xED); self.b(0x67); }
    pub fn rld(self: *Asm) void { self.b(0xED); self.b(0x6F); }
    pub fn adcHlBc(self: *Asm) void { self.b(0xED); self.b(0x4A); }
    pub fn adcHlDe(self: *Asm) void { self.b(0xED); self.b(0x5A); }
    pub fn sbcHlBc(self: *Asm) void { self.b(0xED); self.b(0x42); }
    pub fn sbcHlDe(self: *Asm) void { self.b(0xED); self.b(0x52); }

    // I/O ports
    pub fn outA(self: *Asm, port: u8) void { self.b(0xD3); self.b(port); }
    pub fn inA(self: *Asm, port: u8) void { self.b(0xDB); self.b(port); }

    // Indexed IX / IY loads & arithmetic
    pub fn ldFromIX(self: *Asm, reg: u3, disp: i8) void {
        self.b(0xDD);
        self.b(0x46 | (@as(u8, reg) << 3));
        self.b(@bitCast(disp));
    }
    pub fn ldToIX(self: *Asm, disp: i8, reg: u3) void {
        self.b(0xDD);
        self.b(0x70 | @as(u8, reg));
        self.b(@bitCast(disp));
    }
    pub fn ldFromIY(self: *Asm, reg: u3, disp: i8) void {
        self.b(0xFD);
        self.b(0x46 | (@as(u8, reg) << 3));
        self.b(@bitCast(disp));
    }
    pub fn ldToIY(self: *Asm, disp: i8, reg: u3) void {
        self.b(0xFD);
        self.b(0x70 | @as(u8, reg));
        self.b(@bitCast(disp));
    }
    pub fn addIxDe(self: *Asm) void { self.b(0xDD); self.b(0x19); }
    pub fn addIyDe(self: *Asm) void { self.b(0xFD); self.b(0x19); }
    pub fn ddcb(self: *Asm, disp: i8, cb_op: u8) void {
        self.b(0xDD);
        self.b(0xCB);
        self.b(@bitCast(disp));
        self.b(cb_op);
    }
    pub fn fdcb(self: *Asm, disp: i8, cb_op: u8) void {
        self.b(0xFD);
        self.b(0xCB);
        self.b(@bitCast(disp));
        self.b(cb_op);
    }
};
