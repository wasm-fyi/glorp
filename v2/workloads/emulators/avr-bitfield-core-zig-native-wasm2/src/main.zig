const REGS: usize = 32;
const SRAM_SIZE: usize = 256;

var regf: [REGS]u8 = undefined;
var sram: [SRAM_SIZE]u8 = undefined;
var sram_out: [SRAM_SIZE]u8 = undefined;

// SREG flags: bit 0 = Carry, bit 1 = Zero, bit 2 = Negative
export fn benchmark() u32 {
    for (0..REGS) |i| regf[i] = @intCast((i * 19 + 7) & 0xff);
    for (0..SRAM_SIZE) |i| sram[i] = @intCast((i * 37 + 13) & 0xff);

    var sreg: u8 = 0;
    var acc: u32 = 0x55aa33cc;

    // Run 64 passes of AVR-style register ALU, shift, and carry-flag routines over SRAM.
    for (0..64) |pass| {
        for (0..SRAM_SIZE) |addr| {
            const rd: usize = addr & 31;
            const rr: usize = (addr + pass + 3) & 31;
            var a: u8 = regf[rd] ^ sram[addr];
            const b: u8 = regf[rr];
            const carry_in: u16 = sreg & 1;

            // ADC Rd, Rr
            const sum: u16 = @as(u16, a) + @as(u16, b) + carry_in;
            a = @intCast(sum & 0xff);
            sreg = if (sum > 255) 1 else 0;
            if (a == 0) sreg |= 2;
            if ((a & 0x80) != 0) sreg |= 4;

            // ROR Rd (rotate right through carry)
            const new_c: u8 = a & 1;
            a = (a >> 1) | ((sreg & 1) << 7);
            sreg = (sreg & 0xfe) | new_c;

            // SUB Rd, Rr with borrow
            const diff: i16 = @as(i16, a) - @as(i16, b >> 1) - @as(i16, sreg & 1);
            a = @intCast(diff & 0xff);
            sreg = if (diff < 0) 1 else 0;

            // SWAP nibbles and EOR
            a = ((a << 4) | (a >> 4)) ^ @as(u8, @intCast((pass + addr) & 0xff));

            regf[rd] = a;
            sram[addr] = a;
            acc = (acc *% 33) ^ (@as(u32, a) +% @as(u32, sreg));
        }
    }

    @memcpy(sram_out[0..SRAM_SIZE], sram[0..SRAM_SIZE]);
    var h: u32 = acc;
    for (0..SRAM_SIZE) |i| {
        h = (h *% 16777619) ^ sram_out[i];
    }
    return h;
}
