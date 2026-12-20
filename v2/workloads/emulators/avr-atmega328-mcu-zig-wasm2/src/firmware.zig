const AvrMcu = @import("avr.zig").AvrMcu;

const Asm = struct {
    flash: *[16384]u16,
    pos: u16,

    fn emit(self: *Asm, w: u16) void {
        self.flash[self.pos] = w;
        self.pos +%= 1;
    }

    fn emitAt(self: *Asm, addr: u16, w: u16) void {
        self.flash[addr] = w;
    }

    fn nop(_: *Asm) u16 {
        return 0x0000;
    }
    fn brk(_: *Asm) u16 {
        return 0x9598;
    }
    fn ret(_: *Asm) u16 {
        return 0x9508;
    }
    fn reti(_: *Asm) u16 {
        return 0x9518;
    }
    fn sei(_: *Asm) u16 {
        return 0x9478;
    }
    fn ldi(_: *Asm, rd: u5, k: u8) u16 {
        const d: u16 = rd - 16;
        return 0xE000 | ((@as(u16, k) & 0xF0) << 4) | (d << 4) | (@as(u16, k) & 0x0F);
    }
    fn out(_: *Asm, io_a: u6, rr: u5) u16 {
        return 0xB800 | ((@as(u16, io_a) & 0x30) << 5) | (@as(u16, rr) << 4) | (@as(u16, io_a) & 0x0F);
    }
    fn in_(_: *Asm, rd: u5, io_a: u6) u16 {
        return 0xB000 | ((@as(u16, io_a) & 0x30) << 5) | (@as(u16, rd) << 4) | (@as(u16, io_a) & 0x0F);
    }
    fn add(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x0C00 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn adc(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x1C00 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn sub(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x1800 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn subi(_: *Asm, rd: u5, k: u8) u16 {
        const d: u16 = rd - 16;
        return 0x5000 | ((@as(u16, k) & 0xF0) << 4) | (d << 4) | (@as(u16, k) & 0x0F);
    }
    fn andi(_: *Asm, rd: u5, k: u8) u16 {
        const d: u16 = rd - 16;
        return 0x7000 | ((@as(u16, k) & 0xF0) << 4) | (d << 4) | (@as(u16, k) & 0x0F);
    }
    fn eor(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x2400 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn mov(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x2C00 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn mul(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x9C00 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn inc(_: *Asm, rd: u5) u16 {
        return 0x9403 | (@as(u16, rd) << 4);
    }
    fn dec(_: *Asm, rd: u5) u16 {
        return 0x940A | (@as(u16, rd) << 4);
    }
    fn cpi(_: *Asm, rd: u5, k: u8) u16 {
        const d: u16 = rd - 16;
        return 0x3000 | ((@as(u16, k) & 0xF0) << 4) | (d << 4) | (@as(u16, k) & 0x0F);
    }
    fn cpse(_: *Asm, rd: u5, rr: u5) u16 {
        return 0x1000 | ((@as(u16, rr) & 0x10) << 5) | (@as(u16, rd) << 4) | (@as(u16, rr) & 0x0F);
    }
    fn adiw(_: *Asm, rdl: u5, k: u6) u16 {
        const d: u16 = (rdl - 24) >> 1;
        return 0x9600 | ((@as(u16, k) & 0x30) << 2) | (d << 4) | (@as(u16, k) & 0x0F);
    }
    fn push(_: *Asm, rr: u5) u16 {
        return 0x920F | (@as(u16, rr) << 4);
    }
    fn pop(_: *Asm, rd: u5) u16 {
        return 0x900F | (@as(u16, rd) << 4);
    }
    fn lpmZPlus(_: *Asm, rd: u5) u16 {
        return 0x9005 | (@as(u16, rd) << 4);
    }
    fn stXPlus(_: *Asm, rr: u5) u16 {
        return 0x920D | (@as(u16, rr) << 4);
    }
    fn ldXPlus(_: *Asm, rd: u5) u16 {
        return 0x900D | (@as(u16, rd) << 4);
    }
    fn jmp(self: *Asm, target: u16) void {
        self.emit(0x940C);
        self.emit(target);
    }
    fn call(self: *Asm, target: u16) void {
        self.emit(0x940E);
        self.emit(target);
    }
    fn sts(self: *Asm, addr: u16, rr: u5) void {
        self.emit(0x9200 | (@as(u16, rr) << 4));
        self.emit(addr);
    }
    fn lds(self: *Asm, rd: u5, addr: u16) void {
        self.emit(0x9000 | (@as(u16, rd) << 4));
        self.emit(addr);
    }
    fn brne(_: *Asm, rel: i7) u16 {
        const u: u7 = @bitCast(rel);
        return 0xF401 | (@as(u16, u) << 3);
    }
    fn brcc(_: *Asm, rel: i7) u16 {
        const u: u7 = @bitCast(rel);
        return 0xF400 | (@as(u16, u) << 3);
    }
    fn brcs(_: *Asm, rel: i7) u16 {
        const u: u7 = @bitCast(rel);
        return 0xF000 | (@as(u16, u) << 3);
    }
    fn brvs(_: *Asm, rel: i7) u16 {
        const u: u7 = @bitCast(rel);
        return 0xF003 | (@as(u16, u) << 3);
    }
};

pub fn installFirmware(mcu: *AvrMcu) void {
    mcu.flash = @splat(0);
    var a = Asm{ .flash = &mcu.flash, .pos = 0x0000 };

    const reset_addr: u16 = 0x0080;
    const isr_compa_addr: u16 = 0x0200;
    const isr_ovf_addr: u16 = 0x0240;
    const sub_sreg_test: u16 = 0x0300;
    const sub_fir_mac: u16 = 0x0400;
    const lut_word_addr: u16 = 0x0600; // byte addr 0x0C00

    // Vector table
    a.pos = 0x0000;
    a.jmp(reset_addr);
    a.pos = 0x001C;
    a.jmp(isr_compa_addr);
    a.pos = 0x0020;
    a.jmp(isr_ovf_addr);

    // Flash Lookup Table at word 0x0600 (32 bytes = 16 words)
    a.pos = lut_word_addr;
    var i: u16 = 0;
    while (i < 16) : (i += 1) {
        const b0: u8 = @truncate((i * 17 + 5) & 0xFF);
        const b1: u8 = @truncate(((i * 17 + 13) ^ 0x5A) & 0xFF);
        a.emit(@as(u16, b0) | (@as(u16, b1) << 8));
    }

    // ISR TIMER0_COMPA at 0x0200: increment SRAM[0x0100], modulate OCR0B
    a.pos = isr_compa_addr;
    a.emit(a.push(16));
    a.emit(a.in_(16, 0x3F)); // SREG
    a.emit(a.push(16));
    a.lds(16, 0x0100);
    a.emit(a.inc(16));
    a.sts(0x0100, 16);
    a.emit(a.in_(16, 0x28)); // OCR0B
    a.emit(a.subi(16, 0xFA)); // +6
    a.emit(a.andi(16, 0x7F));
    a.emit(a.out(0x28, 16));
    a.emit(a.pop(16));
    a.emit(a.out(0x3F, 16));
    a.emit(a.pop(16));
    a.emit(a.reti());

    // ISR TIMER0_OVF at 0x0240: increment SRAM[0x0101], toggle PORTB bit 5
    a.pos = isr_ovf_addr;
    a.emit(a.push(16));
    a.emit(a.in_(16, 0x3F));
    a.emit(a.push(16));
    a.lds(16, 0x0101);
    a.emit(a.inc(16));
    a.sts(0x0101, 16);
    a.emit(a.in_(16, 0x05)); // PORTB
    a.emit(a.ldi(17, 0x20));
    a.emit(a.eor(16, 17));
    a.emit(a.out(0x05, 16));
    a.emit(a.pop(16));
    a.emit(a.out(0x3F, 16));
    a.emit(a.pop(16));
    a.emit(a.reti());

    // Subroutine: SREG arithmetic/flag + CPSE over 2-word JMP test at 0x0300
    a.pos = sub_sreg_test;
    a.emit(a.ldi(16, 0x7F));
    a.emit(a.ldi(17, 0x02));
    a.emit(a.add(16, 17)); // 0x7F + 2 = 0x81 -> sets V, N, H
    a.emit(a.brvs(1));
    a.emit(a.brk()); // fail if V not set
    a.emit(a.ldi(18, 0x05));
    a.emit(a.ldi(19, 0x0A));
    a.emit(a.sub(18, 19)); // 5 - 10 -> sets C
    a.emit(a.brcs(1));
    a.emit(a.brk());
    // CPSE over 2-word JMP!
    a.emit(a.ldi(20, 42));
    a.emit(a.ldi(21, 42));
    a.emit(a.cpse(20, 21));
    a.jmp(0x0000); // MUST BE SKIPPED (2 words)
    a.emit(a.ldi(22, 0xA5));
    a.sts(0x0102, 22);
    a.emit(a.ret());

    // Subroutine: FIR/MAC over 32-byte Flash LUT -> SRAM[0x0120..0x013F] + 16-bit accum at 0x0104..0x0105
    a.pos = sub_fir_mac;
    a.emit(a.ldi(30, @truncate(lut_word_addr << 1))); // ZL
    a.emit(a.ldi(31, @truncate((lut_word_addr << 1) >> 8))); // ZH
    a.emit(a.ldi(26, 0x20)); // XL
    a.emit(a.ldi(27, 0x01)); // XH = 0x0120
    a.emit(a.ldi(24, 0)); // R24 = acc_lo
    a.emit(a.ldi(25, 0)); // R25 = acc_hi
    a.emit(a.ldi(18, 32)); // loop count
    a.emit(a.ldi(19, 13)); // multiplier coeff
    const mac_loop = a.pos;
    a.emit(a.lpmZPlus(16)); // R16 = *Z++
    a.emit(a.stXPlus(16)); // *X++ = R16
    a.emit(a.mul(16, 19)); // R1:R0 = R16 * 13
    a.emit(a.add(24, 0));
    a.emit(a.adc(25, 1));
    a.emit(a.adiw(24, 1)); // R25:R24 += 1
    a.emit(a.dec(18));
    const rel_mac: i7 = @intCast(@as(i32, mac_loop) - @as(i32, a.pos + 1));
    a.emit(a.brne(rel_mac));
    a.sts(0x0104, 24);
    a.sts(0x0105, 25);
    a.emit(a.ret());

    // Reset entry at 0x0080
    a.pos = reset_addr;
    // Init SP = 0x08FF
    a.emit(a.ldi(16, 0xFF));
    a.emit(a.out(0x3D, 16));
    a.emit(a.ldi(16, 0x08));
    a.emit(a.out(0x3E, 16));

    // Configure DDRD/DDRB outputs
    a.emit(a.ldi(16, 0x60)); // PD6 (OC0A), PD5 (OC0B)
    a.emit(a.out(0x0A, 16)); // DDRD
    a.emit(a.ldi(16, 0x20));
    a.emit(a.out(0x04, 16)); // DDRB

    // Run 2-word CALL SREG self-test
    a.call(sub_sreg_test);

    // Configure Timer0 Fast PWM: WGM01:0=3, COM0A=2, COM0B=2 -> TCCR0A = 0xA3
    a.emit(a.ldi(16, 0xA3));
    a.emit(a.out(0x24, 16));
    a.emit(a.ldi(16, 96)); // OCR0A = 96 (~37.5% duty)
    a.emit(a.out(0x27, 16));
    a.emit(a.ldi(16, 32)); // OCR0B = 32
    a.emit(a.out(0x28, 16));
    // Enable OCIE0A | TOIE0 -> TIMSK0 = 0x03 (at data addr 0x006E)
    a.emit(a.ldi(16, 0x03));
    a.sts(0x006E, 16);
    // Start Timer0 prescaler = 8 (CS01=1 -> TCCR0B = 0x02)
    a.emit(a.ldi(16, 0x02));
    a.emit(a.out(0x25, 16));
    a.emit(a.sei());

    // Run 12 outer iterations of FIR MAC + PWM observation loop
    a.emit(a.ldi(23, 12));
    const outer_loop = a.pos;
    a.call(sub_fir_mac);
    // Small inner busy loop to let Timer0 fire compare matches and overflows
    a.emit(a.ldi(22, 180));
    a.emit(a.nop());
    a.emit(a.dec(22));
    a.emit(a.brne(-3));
    a.emit(a.dec(23));
    const rel_outer: i7 = @intCast(@as(i32, outer_loop) - @as(i32, a.pos + 1));
    a.emit(a.brne(rel_outer));

    // Read back SRAM[0x0120..0x013F] via X pointer and fold into R20
    a.emit(a.ldi(26, 0x20));
    a.emit(a.ldi(27, 0x01));
    a.emit(a.ldi(20, 0));
    a.emit(a.ldi(18, 32));
    const sum_loop = a.pos;
    a.emit(a.ldXPlus(16));
    a.emit(a.add(20, 16));
    a.emit(a.dec(18));
    const rel_sum: i7 = @intCast(@as(i32, sum_loop) - @as(i32, a.pos + 1));
    a.emit(a.brne(rel_sum));
    a.sts(0x0106, 20);

    a.emit(a.brk());
}
