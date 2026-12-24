const MEM_WORDS: usize = 512;

var mem: [MEM_WORDS]u16 = undefined;
var mem_backup: [MEM_WORDS]u16 = undefined;
var regs: [8]u16 = undefined;

fn sext(val: u16, bits: u5) u16 {
    const shift: u4 = @intCast(16 - @as(u16, bits));
    const s: i16 = @bitCast(val << shift);
    return @bitCast(s >> shift);
}

fn updateCC(val: u16) u8 {
    if (val == 0) return 2; // Z
    if ((val & 0x8000) != 0) return 4; // N
    return 1; // P
}

export fn benchmark() u32 {
    for (0..MEM_WORDS) |i| mem[i] = 0;
    for (0..8) |i| regs[i] = 0;

    // Seed data array at words 128..256.
    var s: u16 = 0x1357;
    for (0..128) |i| {
        s = s *% 25173 +% 13849;
        mem[128 + i] = s;
    }

    // Deterministic LC-3 program at word 0:
    // R0 = sum, R1 = base ptr (128), R2 = count (128), R3 = temp, R4 = xor-acc
    mem[0] = 0x5020; // AND R0, R0, #0
    mem[1] = 0x2210; // LD R1, +16 (word 18 = 128)
    mem[2] = 0x2410; // LD R2, +16 (word 19 = 128)
    mem[3] = 0x5820; // AND R4, R4, #0
    // Loop at word 4:
    mem[4] = 0x6640; // LDR R3, R1, #0
    mem[5] = 0x1003; // ADD R0, R0, R3
    mem[6] = 0x98e0; // NOT R4, R3
    mem[7] = 0x1880; // ADD R4, R4, R0
    mem[8] = 0x7840; // STR R4, R1, #0
    mem[9] = 0x1261; // ADD R1, R1, #1
    mem[10] = 0x14bf; // ADD R2, R2, #-1
    mem[11] = 0x03f8; // BRp -8 (back to word 4)
    mem[12] = 0xf025; // HALT
    mem[18] = 128;
    mem[19] = 128;

    var pc: u16 = 0;
    var cc: u8 = 2;
    var cycles: u32 = 0;

    while (cycles < 4000) : (cycles += 1) {
        const instr = mem[pc & (MEM_WORDS - 1)];
        pc +%= 1;
        const op = instr >> 12;
        if (op == 0xf) break;

        const dr: usize = @intCast((instr >> 9) & 7);
        const sr1: usize = @intCast((instr >> 6) & 7);

        if (op == 0x1) { // ADD
            if ((instr & 0x20) != 0) {
                regs[dr] = regs[sr1] +% sext(instr & 0x1f, 5);
            } else {
                const sr2: usize = @intCast(instr & 7);
                regs[dr] = regs[sr1] +% regs[sr2];
            }
            cc = updateCC(regs[dr]);
        } else if (op == 0x5) { // AND
            if ((instr & 0x20) != 0) {
                regs[dr] = regs[sr1] & sext(instr & 0x1f, 5);
            } else {
                const sr2: usize = @intCast(instr & 7);
                regs[dr] = regs[sr1] & regs[sr2];
            }
            cc = updateCC(regs[dr]);
        } else if (op == 0x9) { // NOT
            regs[dr] = ~regs[sr1];
            cc = updateCC(regs[dr]);
        } else if (op == 0x2) { // LD
            const addr = (pc +% sext(instr & 0x1ff, 9)) & (MEM_WORDS - 1);
            regs[dr] = mem[addr];
            cc = updateCC(regs[dr]);
        } else if (op == 0x6) { // LDR
            const addr = (regs[sr1] +% sext(instr & 0x3f, 6)) & (MEM_WORDS - 1);
            regs[dr] = mem[addr];
            cc = updateCC(regs[dr]);
        } else if (op == 0x7) { // STR
            const addr = (regs[sr1] +% sext(instr & 0x3f, 6)) & (MEM_WORDS - 1);
            mem[addr] = regs[dr];
        } else if (op == 0x0) { // BR
            const cond: u8 = @intCast((instr >> 9) & 7);
            if ((cond & cc) != 0) {
                pc +%= sext(instr & 0x1ff, 9);
            }
        }
    }

    @memcpy(mem_backup[0..MEM_WORDS], mem[0..MEM_WORDS]);
    var h: u32 = cycles ^ (@as(u32, regs[0]) << 16) ^ regs[4];
    for (128..256) |i| {
        h = (h *% 16777619) ^ mem_backup[i];
    }
    return h;
}
