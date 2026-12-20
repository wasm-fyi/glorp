const std = @import("std");
const cpu_mod = @import("cpu.zig");
const opcodes = @import("opcodes.zig");
const asm_mod = @import("assembler.zig");
const Z80 = cpu_mod.Z80;
const Asm = asm_mod.Asm;

/// Suite 1: Packed 4-byte (8-digit) BCD Financial Ledger using DAA, RLD, RRD, and EXX shadow bank.
/// Computes 256 packed-BCD additions of 0x00012345 (total = 256 * 12345 = 3,160,320 -> 0x03160320),
/// then 100 packed-BCD subtractions of 0x00004321 (minus 432,100 -> 2,728,220 -> 0x02728220),
/// then exercises RLD / RRD nibble-rotation round-trip invariance over the ledger buffer.
pub fn runBcdDaaSuite(z: *Z80, hasher: *std.hash.Fnv1a_64) bool {
    z.reset();
    z.sp = 0xF000;
    z.pc = 0x0100;

    // Memory map:
    //   0x4000..0x4003 : 4-byte little-endian packed BCD accumulator (init 0)
    //   0x4010..0x4013 : addend = 0x45, 0x23, 0x01, 0x00  (12,345 in packed BCD)
    //   0x4020..0x4023 : subtrahend = 0x21, 0x43, 0x00, 0x00 (4,321 in packed BCD)
    z.ram[0x4010] = 0x45;
    z.ram[0x4011] = 0x23;
    z.ram[0x4012] = 0x01;
    z.ram[0x4013] = 0x00;

    z.ram[0x4020] = 0x21;
    z.ram[0x4021] = 0x43;
    z.ram[0x4022] = 0x00;
    z.ram[0x4023] = 0x00;

    var a = Asm.init(z, 0x0100);
    const l_add_outer = a.newLabel();
    const l_add_inner = a.newLabel();
    const l_sub_outer = a.newLabel();
    const l_sub_inner = a.newLabel();
    const l_rld_loop = a.newLabel();

    // Use shadow register B' as outer counter (256 iterations -> B' = 0 wraps 256 times with DJNZ)
    a.exx();
    a.ldB(0x00); // 256 iterations
    a.exx();

    // --- 256 packed BCD additions ---
    a.bind(l_add_outer);
    a.ldHL(0x4000);
    a.ldDE(0x4010);
    a.ldB(4);
    a.b(0xB7); // OR A (clear Carry)

    a.bind(l_add_inner);
    a.b(0x1A); // LD A, (DE)
    a.b(0x8E); // ADC A, (HL)
    a.daa();
    a.b(0x77); // LD (HL), A
    a.b(0x23); // INC HL
    a.b(0x13); // INC DE
    a.djnz(l_add_inner);

    // Emit low byte of running accumulator to CRC port 0x13 via shadow bank switch
    a.exAf();
    a.b(0x3A);
    a.w(0x4000); // LD A, (0x4000)
    a.outA(0x13);
    a.exAf();

    a.exx();
    a.b(0x05); // DEC B' (sets Z flag; EXX preserves all flags!)
    a.exx();
    a.jrNZ(l_add_outer);

    a.exx();
    a.ldB(100); // 100 subtractions
    a.exx();

    // --- 100 packed BCD subtractions ---
    a.bind(l_sub_outer);
    a.ldHL(0x4000);
    a.ldDE(0x4020);
    a.ldB(4);
    a.b(0xB7); // OR A (clear Carry)

    a.bind(l_sub_inner);
    a.b(0x7E); // LD A, (HL)
    a.exDeHl();
    a.b(0x9E); // SBC A, (HL)  ; HL now points to subtrahend!
    a.exDeHl();
    a.daa();
    a.b(0x77); // LD (HL), A
    a.b(0x23); // INC HL
    a.b(0x13); // INC DE
    a.djnz(l_sub_inner);

    a.exx();
    a.b(0x05); // DEC B'
    a.exx();
    a.jrNZ(l_sub_outer);

    // --- RLD / RRD 3-cycle identity + nibble shuffle check ---
    // Copy 4-byte ledger to 0x4030 using LDIR
    a.ldHL(0x4000);
    a.ldDE(0x4030);
    a.ldBC(4);
    a.ldir();

    // Apply RLD 3 times on each byte (3 RLD rotations restore original A_lo and (HL))
    a.ldHL(0x4030);
    a.ldB(4);
    a.ldA(0xA9);
    a.bind(l_rld_loop);
    a.rld();
    a.rld();
    a.rld();
    a.rrd();
    a.rld();
    a.b(0x23); // INC HL
    a.djnz(l_rld_loop);

    a.di();
    a.halt();
    a.resolve();

    _ = opcodes.runUntilDone(z, 200_000);

    // Verify exact BCD result: 2,728,220 => little-endian bytes: 0x20, 0x82, 0x72, 0x02
    if (z.ram[0x4000] != 0x20 or z.ram[0x4001] != 0x82 or z.ram[0x4002] != 0x72 or z.ram[0x4003] != 0x02) {
        return false;
    }
    // Verify RLD/RRD round-trip preserved 0x4030..0x4033
    if (!std.mem.eql(u8, z.ram[0x4000..0x4004], z.ram[0x4030..0x4034])) {
        return false;
    }

    z.hashState(hasher);
    hasher.update(z.ram[0x4000..0x4040]);
    return true;
}

/// Suite 2: Indexed Struct Array Sort & Block Transfer/Search Engine
/// Uses LDIR to stage 64 4-byte records, IX/IY indexed addressing (IX+d)/(IY+d) to run
/// an in-place bubble/exchange sort by 16-bit key, DDCB/FDCB bit manipulation on flags,
/// LDDR overlapping upward block copy, and CPIR/CPDR forward/backward sentinel search.
pub fn runIndexedSortBlockSuite(z: *Z80, hasher: *std.hash.Fnv1a_64) bool {
    z.reset();
    z.sp = 0xF000;
    z.pc = 0x0200;

    // Seed 64 4-byte records at 0x5000 (256 bytes): [key_lo, key_hi, payload, flags]
    var rng: u32 = 0xC0FFEE42;
    for (0..64) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const base = 0x5000 + i * 4;
        z.ram[base + 0] = @truncate(rng >> 16);
        z.ram[base + 1] = @truncate(rng >> 24);
        z.ram[base + 2] = @truncate(i * 7 + 3);
        z.ram[base + 3] = @truncate((rng >> 8) & 0x3F);
    }
    // Place unique sentinel byte 0xEE in search buffer at 0x6200 + 47
    for (0..128) |i| {
        z.ram[0x6200 + i] = @truncate((i * 13 + 5) & 0x7F);
    }
    z.ram[0x6200 + 47] = 0xEE;

    var a = Asm.init(z, 0x0200);
    const l_outer = a.newLabel();
    const l_inner = a.newLabel();
    const l_no_swap = a.newLabel();
    const l_do_swap = a.newLabel();
    const l_flag_loop = a.newLabel();
    const l_flag_even = a.newLabel();
    const l_flag_next = a.newLabel();

    // 1. Copy 256 bytes from 0x5000 -> 0x5200 using LDIR
    a.ldHL(0x5000);
    a.ldDE(0x5200);
    a.ldBC(256);
    a.ldir();

    // 2. Bubble sort 64 records at 0x5200 using IX (record j) and IY (record j+1)
    // Sort key: unsigned 16-bit (key_hi = offset +1, key_lo = offset +0)
    a.ldC(63); // outer passes = 63
    a.bind(l_outer);
    a.ldIX(0x5200);
    a.ldIY(0x5204);
    a.b(0x41); // LD B, C  (inner count = outer pass remaining)

    a.bind(l_inner);
    // Compare key_hi: A = (IY+1), CP (IX+1)
    // Wait: if (IX+1) > (IY+1), swap. Compare (IX+1) vs (IY+1):
    //   A = (IX+1); CP (IY+1) -> if Carry (IX < IY) no swap; if NZ (IX > IY) swap; if Z compare lo!
    a.ldFromIX(7, 1); // LD A, (IX+1)
    a.b(0xFD);
    a.b(0xBE);
    a.b(1); // CP (IY+1)
    a.jrC(l_no_swap);
    a.jrNZ(l_do_swap);

    // key_hi equal -> compare key_lo
    a.ldFromIX(7, 0); // LD A, (IX+0)
    a.b(0xFD);
    a.b(0xBE);
    a.b(0); // CP (IY+0)
    a.jrC(l_no_swap);
    a.jrZ(l_no_swap);

    // Swap 4 bytes between (IX+0..3) and (IY+0..3) using D and E
    a.bind(l_do_swap);
    inline for (0..4) |off| {
        a.ldFromIX(2, @intCast(off)); // LD D, (IX+off)
        a.ldFromIY(3, @intCast(off)); // LD E, (IY+off)
        a.ldToIX(@intCast(off), 3); // LD (IX+off), E
        a.ldToIY(@intCast(off), 2); // LD (IY+off), D
    }

    a.bind(l_no_swap);
    a.ldDE(4);
    a.addIxDe();
    a.addIyDe();
    a.djnz(l_inner);

    a.b(0x0D); // DEC C
    a.jrNZ(l_outer);

    // 3. Flag pass using DDCB / FDCB:
    //    For all 64 records: BIT 0, (IX+0); if odd -> SET 7, (IX+3); else -> RES 7, (IX+3) & RLC (IX+3)
    a.ldIX(0x5200);
    a.ldDE(4);
    a.ldB(64);
    a.bind(l_flag_loop);
    a.ddcb(0, 0x46); // BIT 0, (IX+0)
    a.jrZ(l_flag_even);
    a.ddcb(3, 0xFE); // SET 7, (IX+3)
    a.jr(l_flag_next);
    a.bind(l_flag_even);
    a.ddcb(3, 0xBE); // RES 7, (IX+3)
    a.ddcb(3, 0x06); // RLC (IX+3)
    a.bind(l_flag_next);
    a.addIxDe();
    a.djnz(l_flag_loop);

    // 4. Overlapping upward block copy (0x5200..0x52FF -> 0x5210..0x530F) using LDDR
    a.ldHL(0x52FF);
    a.ldDE(0x530F);
    a.ldBC(256);
    a.lddr();

    // 5. Forward search via CPIR for sentinel 0xEE in 0x6200..0x627F
    //    Store found HL (points 1 past match -> 0x6200 + 48) into 0x6300
    a.ldHL(0x6200);
    a.ldBC(128);
    a.ldA(0xEE);
    a.cpir();
    a.b(0x22);
    a.w(0x6300); // LD (0x6300), HL
    a.b(0xED);
    a.b(0x43);
    a.w(0x6302); // LD (0x6302), BC

    // 6. Backward search via CPDR from 0x627F down for 0xEE
    //    Store found HL (points 1 before match -> 0x6200 + 46) into 0x6304
    a.ldHL(0x627F);
    a.ldBC(128);
    a.ldA(0xEE);
    a.cpdr();
    a.b(0x22);
    a.w(0x6304); // LD (0x6304), HL

    a.di();
    a.halt();
    a.resolve();

    _ = opcodes.runUntilDone(z, 300_000);

    // Verify sorted order in shifted copy 0x5210..0x530F (64 records)
    var prev_key: u16 = 0;
    for (0..64) |i| {
        const base = 0x5210 + i * 4;
        const key: u16 = @as(u16, z.ram[base]) | (@as(u16, z.ram[base + 1]) << 8);
        if (i > 0 and key < prev_key) return false;
        prev_key = key;
    }
    // Verify CPIR found index 47 (HL = 0x6230, BC = 80) and CPDR found index 47 (HL = 0x622E)
    if (z.read16(0x6300) != 0x6230) return false;
    if (z.read16(0x6302) != 80) return false;
    if (z.read16(0x6304) != 0x622E) return false;

    z.hashState(hasher);
    hasher.update(z.ram[0x5210..0x5310]);
    return true;
}

/// Suite 3: Dual-Bank Shadow Coroutine (LFSR in shadow bank + CRC-16 + 16-bit ADC/SBC in primary)
/// + Block I/O FIFO streaming with OTIR and INIR.
pub fn runShadowBankAndIoSuite(z: *Z80, hasher: *std.hash.Fnv1a_64) bool {
    z.reset();
    z.sp = 0xF000;
    z.pc = 0x0400;

    var a = Asm.init(z, 0x0400);
    const l_gen = a.newLabel();
    const l_no_xor = a.newLabel();
    const l_crc_bit = a.newLabel();
    const l_crc_no_poly = a.newLabel();

    // Reset FIFO & CRC port
    a.ldA(0);
    a.outA(0x15);
    a.outA(0x21);

    // Shadow bank holds 16-bit Galois LFSR state in HL' = 0xACE1 and write ptr in DE' = 0x7000
    a.exx();
    a.ldHL(0xACE1);
    a.ldDE(0x7000);
    a.exx();

    // Primary bank holds software CRC-16 in HL = 0xFFFF, counter C = 64 bytes
    a.ldHL(0xFFFF);
    a.ldC(64);

    a.bind(l_gen);
    // Step shadow LFSR (16-bit Galois polynomial 0xB400):
    a.exx();
    a.b(0xCB);
    a.b(0x3C); // SRL H
    a.b(0xCB);
    a.b(0x1D); // RR L
    a.jrNC(l_no_xor);
    a.b(0x7C); // LD A, H
    a.b(0xEE);
    a.b(0xB4); // XOR 0xB4
    a.b(0x67); // LD H, A
    a.bind(l_no_xor);
    // Produce byte A = H ^ L, store into (DE'), advance DE'
    a.b(0x7C); // LD A, H
    a.b(0xAD); // XOR L
    a.b(0x12); // LD (DE), A
    a.b(0x13); // INC DE
    a.exx();

    // Feed byte A to hardware CRC port 0x13 AND compute software CRC-16-CCITT in primary HL
    a.outA(0x13);
    a.b(0xAC); // XOR H
    a.b(0x67); // LD H, A
    a.ldB(8);
    a.bind(l_crc_bit);
    a.b(0x29); // ADD HL, HL  (shift left, MSB -> Carry)
    a.jrNC(l_crc_no_poly);
    a.b(0x7C); // LD A, H
    a.b(0xEE);
    a.b(0x10); // XOR 0x10
    a.b(0x67); // LD H, A
    a.b(0x7D); // LD A, L
    a.b(0xEE);
    a.b(0x21); // XOR 0x21
    a.b(0x6F); // LD L, A
    a.bind(l_crc_no_poly);
    a.djnz(l_crc_bit);

    a.b(0x0D); // DEC C
    a.jrNZ(l_gen);

    // Save software CRC-16 to 0x7100
    a.b(0x22);
    a.w(0x7100); // LD (0x7100), HL

    // Read hardware CRC-16 back from ports 0x13 (lo) & 0x15 (hi) into DE and verify via SBC HL, DE!
    a.inA(0x13);
    a.b(0x5F); // LD E, A
    a.inA(0x15);
    a.b(0x57); // LD D, A
    a.b(0xB7); // OR A (clear Carry)
    a.sbcHlDe(); // HL = sw_crc - hw_crc (must be 0x0000!)
    a.b(0x22);
    a.w(0x7102); // LD (0x7102), HL

    // Stream 64 generated bytes at 0x7000 out to FIFO port 0x20 via OTIR, then read back via INIR to 0x7080!
    a.ldHL(0x7000);
    a.ldB(64);
    a.ldC(0x20);
    a.otir();

    a.ldHL(0x7080);
    a.ldB(64);
    a.ldC(0x20);
    a.inir();

    a.di();
    a.halt();
    a.resolve();

    _ = opcodes.runUntilDone(z, 100_000);

    // Verify software CRC-16 == hardware CRC-16 (SBC HL, DE == 0)
    if (z.read16(0x7102) != 0) return false;
    // Verify OTIR -> FIFO (XOR 0x5A) -> INIR round-trip across all 64 bytes
    for (0..64) |i| {
        if (z.ram[0x7080 + i] != (z.ram[0x7000 + i] ^ 0x5A)) return false;
    }

    z.hashState(hasher);
    hasher.update(z.ram[0x7000..0x7104]);
    return true;
}

/// Suite 4: Interrupt Modes IM 0, IM 1, IM 2 and NMI Hardware Vector Verification.
/// Exercises:
///   - IM 0 with RST 0x10 (opcode 0xD7) delivered on data bus
///   - IM 1 fixed vector at 0x0038 with periodic hardware timer interrupts + HALT wakeups
///   - IM 2 vectored table at 0xFE00 (I = 0xFE, bus byte = 0x40 -> ISR at 0x0900) with RETI
///   - NMI at 0x0066 interrupting masked/unmasked sections and returning via RETN
pub fn runInterruptModesSuite(z: *Z80, hasher: *std.hash.Fnv1a_64) bool {
    z.reset();
    z.sp = 0xEFFF;
    z.pc = 0x0500;

    // ISR counters in RAM:
    //   0x8000 : IM0 (RST 0x10) counter
    //   0x8001 : IM1 (0x0038) counter
    //   0x8002 : IM2 (0x0900) counter
    //   0x8003 : NMI (0x0066) counter
    //   0x8004 : LD A,I IFF2 flag capture

    var a = Asm.init(z, 0x0010);
    // --- IM0 ISR at 0x0010 (via bus opcode RST 0x10 = 0xD7) ---
    a.pushAF();
    a.pushHL();
    a.ldHL(0x8000);
    a.b(0x34); // INC (HL)
    a.popHL();
    a.popAF();
    a.ei();
    a.ret();

    // --- IM1 ISR at 0x0038 ---
    a.org(0x0038);
    a.pushAF();
    a.pushHL();
    a.ldHL(0x8001);
    a.b(0x34); // INC (HL)
    a.popHL();
    a.popAF();
    a.ei();
    a.ret();

    // --- NMI ISR at 0x0066 ---
    a.org(0x0066);
    a.pushAF();
    a.pushHL();
    a.ldHL(0x8003);
    a.b(0x34); // INC (HL)
    a.popHL();
    a.popAF();
    a.retn();

    // --- IM2 ISR at 0x0900 ---
    a.org(0x0900);
    a.pushAF();
    a.pushHL();
    a.ldHL(0x8002);
    a.b(0x34); // INC (HL)
    a.popHL();
    a.popAF();
    a.ei();
    a.reti();

    // Populate IM2 vector table entry at 0xFE40 -> 0x0900
    z.write16(0xFE40, 0x0900);

    // --- Main program at 0x0500 ---
    a.org(0x0500);
    const l_im0 = a.newLabel();
    const l_im1 = a.newLabel();
    const l_im2 = a.newLabel();

    // Phase A: Test IM 0 (fire 5 interrupts with bus opcode 0xD7 = RST 0x10)
    // Uses DI; OUT (0x14), A; EI; HALT to exercise EI's one-instruction delay before HALT!
    a.im0();
    a.ldA(0xD7);
    a.outA(0x11); // irq_bus_byte = RST 0x10
    a.ldB(5);
    a.bind(l_im0);
    a.di();
    a.ldA(1);
    a.outA(0x14); // assert INT while masked
    a.ei(); // EI takes effect AFTER the next instruction (HALT)
    a.halt(); // enters HALT, then wakes immediately on IM0 interrupt!
    a.djnz(l_im0);

    // Phase B: Test IM 1 with periodic hardware timer (period = 50 * 4 = 200 T-states > ISR ~90 T-states)
    a.di();
    a.im1();
    a.ldA(50);
    a.outA(0x10); // enable timer
    a.ei();
    a.ldB(8);
    a.bind(l_im1);
    a.halt(); // wait for 8 timer interrupts in IM 1
    a.djnz(l_im1);
    a.di();
    a.ldA(0);
    a.outA(0x10); // disable timer

    // Phase C: Test IM 2 with I = 0xFE, bus byte = 0x40 -> vector 0xFE40 -> 0x0900
    a.ldA(0xFE);
    a.ldIA(); // LD I, A
    a.ldA(0x40);
    a.outA(0x11); // bus vector byte = 0x40
    a.im2();
    a.ldB(6);
    a.bind(l_im2);
    a.di();
    a.ldA(1);
    a.outA(0x14); // assert INT while masked
    a.ei();
    a.halt(); // wake on IM2 interrupt!
    a.djnz(l_im2);

    // Phase D: Test NMI while interrupts are disabled (DI) AND capture IFF2 via LD A, I
    a.di();
    a.ldA(1);
    a.outA(0x12); // trigger NMI #1 while IFF1=0
    a.nop();
    a.ei();
    a.ldA(1);
    a.outA(0x12); // trigger NMI #2 while IFF1=1 (RETN must restore IFF1=1!)
    a.nop();
    a.ldAI(); // LD A, I (sets P/V = IFF2; A = 0xFE)
    a.b(0x32);
    a.w(0x8004); // LD (0x8004), A
    a.pushAF();
    a.popBC();
    a.b(0x79); // LD A, C (flags!)
    a.b(0x32);
    a.w(0x8005); // LD (0x8005), A

    a.di();
    a.halt();
    a.resolve();

    _ = opcodes.runUntilDone(z, 50_000);

    // Assert exact ISR counts: IM0=5, IM1=8, IM2=6, NMI=2, I=0xFE, P/V set in flags
    if (z.ram[0x8000] != 5) return false;
    if (z.ram[0x8001] != 8) return false;
    if (z.ram[0x8002] != 6) return false;
    if (z.ram[0x8003] != 2) return false;
    if (z.ram[0x8004] != 0xFE) return false;
    if ((z.ram[0x8005] & cpu_mod.FLAG_PV) == 0) return false;

    z.hashState(hasher);
    hasher.update(z.ram[0x8000..0x8010]);
    return true;
}

/// Suite 5: Sieve of Eratosthenes up to 2048 in Z80 assembly using CB bit-ops & IX addressing.
/// Computes all primes < 2048 (exact count = 309) and their sum mod 65536.
pub fn runPrimeSieveSuite(z: *Z80, hasher: *std.hash.Fnv1a_64) bool {
    z.reset();
    z.sp = 0xF000;
    z.pc = 0x0600;

    // Byte sieve array at 0x9000..0x97FF (2048 bytes: 0 = prime, 1 = composite)
    z.ram[0x9000] = 1;
    z.ram[0x9001] = 1;

    var a = Asm.init(z, 0x0600);
    const l_p_loop = a.newLabel();
    const l_next_p = a.newLabel();
    const l_mark_loop = a.newLabel();
    const l_count_start = a.newLabel();
    const l_count_loop = a.newLabel();
    const l_not_prime = a.newLabel();

    // Outer loop p = 2..45 (since 46*46 = 2116 > 2048)
    a.ldBC(2); // BC = p
    a.bind(l_p_loop);
    // Check sieve[0x9000 + p]: HL = 0x9000 + BC
    a.ldHL(0x9000);
    a.b(0x09); // ADD HL, BC
    a.b(0xCB);
    a.b(0x46); // BIT 0, (HL)
    a.jrNZ(l_next_p);

    // Mark multiples starting at m = p + p (HL = 0x9000 + 2*p, step BC until HL >= 0x9800)
    a.b(0x09); // ADD HL, BC  (HL = 0x9000 + 2*p)
    a.bind(l_mark_loop);
    // Check if H >= 0x98
    a.b(0x7C); // LD A, H
    a.b(0xFE);
    a.b(0x98); // CP 0x98
    a.jrNC(l_next_p);
    a.b(0xCB);
    a.b(0xC6); // SET 0, (HL)
    a.b(0x09); // ADD HL, BC
    a.jr(l_mark_loop);

    a.bind(l_next_p);
    a.b(0x03); // INC BC
    a.b(0x79); // LD A, C
    a.b(0xFE);
    a.b(46); // CP 46
    a.jrNZ(l_p_loop);

    // Count primes in 0x9000..0x97FF and sum their indices mod 65536
    // DE = prime count, IX = prime sum, HL = current pointer (0x9000..0x97FF), BC = index (0..2047)
    a.bind(l_count_start);
    a.ldHL(0x9000);
    a.ldDE(0);
    a.ldBC(0);
    a.ldIX(0);

    a.bind(l_count_loop);
    a.b(0xCB);
    a.b(0x46); // BIT 0, (HL)
    a.jrNZ(l_not_prime);
    a.b(0x13); // INC DE (count++)
    a.b(0xDD);
    a.b(0x09); // ADD IX, BC (sum += index)
    a.bind(l_not_prime);
    a.b(0x23); // INC HL
    a.b(0x03); // INC BC
    a.b(0x7C); // LD A, H
    a.b(0xFE);
    a.b(0x98); // CP 0x98
    a.jrNZ(l_count_loop);

    // Store count (DE) at 0x9800 and sum (IX) at 0x9802
    a.b(0xED);
    a.b(0x53);
    a.w(0x9800); // LD (0x9800), DE
    a.b(0xDD);
    a.b(0x22);
    a.w(0x9802); // LD (0x9802), IX

    a.di();
    a.halt();
    a.resolve();

    _ = opcodes.runUntilDone(z, 400_000);

    // Exact number of primes < 2048 is 309
    if (z.read16(0x9800) != 309) return false;

    z.hashState(hasher);
    hasher.update(z.ram[0x9000..0x9804]);
    return true;
}
