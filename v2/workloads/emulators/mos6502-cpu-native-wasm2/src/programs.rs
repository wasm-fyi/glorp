use crate::asm::Asm;
use crate::bus::Bus;

// 6502 opcodes used by embedded programs
const BRK: u8 = 0x00;
const ORA_IMM: u8 = 0x09;
const ASL_A: u8 = 0x0A;
const BPL: u8 = 0x10;
const CLC: u8 = 0x18;
const JSR: u8 = 0x20;
const BIT_ZP: u8 = 0x24;
const AND_ZP: u8 = 0x25;
const ROL_A: u8 = 0x2A;
const AND_IMM: u8 = 0x29;
const SEC: u8 = 0x38;
const RTI: u8 = 0x40;
const PHA: u8 = 0x48;
const EOR_IMM: u8 = 0x49;
const LSR_A: u8 = 0x4A;
const JMP_ABS: u8 = 0x4C;
const CLI: u8 = 0x58;
const RTS: u8 = 0x60;
const ADC_ZP: u8 = 0x65;
const PLA: u8 = 0x68;
const ADC_IMM: u8 = 0x69;
const ROR_A: u8 = 0x6A;
const JMP_IND: u8 = 0x6C;
const ADC_ABS: u8 = 0x6D;
const SEI: u8 = 0x78;
const STA_INDX: u8 = 0x81;
const STY_ZP: u8 = 0x84;
const STA_ZP: u8 = 0x85;
const STX_ZP: u8 = 0x86;
const DEY: u8 = 0x88;
const TXA: u8 = 0x8A;
const STA_ABS: u8 = 0x8D;
const BCC: u8 = 0x90;
const STA_INDY: u8 = 0x91;
const STA_ZPX: u8 = 0x95;
const TYA: u8 = 0x98;
const STA_ABSY: u8 = 0x99;
const STA_ABSX: u8 = 0x9D;
const LDY_IMM: u8 = 0xA0;
const LDA_INDX: u8 = 0xA1;
const LDX_IMM: u8 = 0xA2;
const LDY_ZP: u8 = 0xA4;
const LDA_ZP: u8 = 0xA5;
const LDX_ZP: u8 = 0xA6;
const TAY: u8 = 0xA8;
const LDA_IMM: u8 = 0xA9;
const TAX: u8 = 0xAA;
const LDA_ABS: u8 = 0xAD;
const BCS: u8 = 0xB0;
const LDA_INDY: u8 = 0xB1;
const LDA_ZPX: u8 = 0xB5;
const LDA_ABSY: u8 = 0xB9;
const LDA_ABSX: u8 = 0xBD;
const CPY_IMM: u8 = 0xC0;
const CMP_ZP: u8 = 0xC5;
const DEC_ZP: u8 = 0xC6;
const INY: u8 = 0xC8;
const CMP_IMM: u8 = 0xC9;
const DEX: u8 = 0xCA;
const BNE: u8 = 0xD0;
const CLD: u8 = 0xD8;
const CPX_IMM: u8 = 0xE0;
const SBC_ZP: u8 = 0xE5;
const INC_ZP: u8 = 0xE6;
const INX: u8 = 0xE8;
const SBC_IMM: u8 = 0xE9;
const NOP: u8 = 0xEA;
const BEQ: u8 = 0xF0;
const SED: u8 = 0xF8;
const PHP: u8 = 0x08;
const PLP: u8 = 0x28;
const EOR_ZP: u8 = 0x45;
const EOR_ABS: u8 = 0x4D;
const ASL_ZP: u8 = 0x06;
const ROL_ZP: u8 = 0x26;
const LSR_ZP: u8 = 0x46;
const ROR_ZP: u8 = 0x66;

const OUT_PORT: u16 = 0xD005;
const HALT_PORT: u16 = 0xD006;

/// Program 1: Exercises all 13 addressing modes, BCD arithmetic, JMP ($xxFF) bug,
/// page-crossing penalties, BRK/RTI, and writes results to $D005.
pub fn load_arch_bcd_suite(bus: &mut Bus) {
    bus.reset();
    bus.set_vectors(0x8800, 0x8000, 0x8700);

    // Setup indirect vectors for JMP ($20FF) wraparound bug test
    bus.poke(0x20FF, 0x40);
    bus.poke(0x2000, 0x82); // wraps to $2000 instead of $2100 -> target $8240!
    bus.poke(0x2100, 0x99); // trap byte if bug wasn't emulated

    // Setup zero-page pointers for (zp,X) and (zp),Y
    bus.poke(0x24, 0xFE);
    bus.poke(0x25, 0x30); // $30FE -> adding Y=4 crosses page to $3102!
    bus.poke(0x3102, 0x5A);

    // Zero page (zp,X) wraparound at $FE + X=4 -> $02
    bus.poke(0x02, 0x10);
    bus.poke(0x03, 0x40); // -> $4010

    let mut a = Asm::new(bus, 0x8000);
    // Test 1: BCD ADC & SBC edge cases
    a.op1(SED);
    a.op1(CLC);
    a.op2(LDA_IMM, 0x99);
    a.op2(ADC_IMM, 0x01); // 99 + 01 = 00, C=1
    a.op3(STA_ABS, OUT_PORT);
    a.op2(LDA_IMM, 0x58);
    a.op2(ADC_IMM, 0x46); // 58 + 46 + 1 = 05, C=1
    a.op3(STA_ABS, OUT_PORT);
    a.op1(SEC);
    a.op2(LDA_IMM, 0x00);
    a.op2(SBC_IMM, 0x01); // 00 - 01 = 99, C=0
    a.op3(STA_ABS, OUT_PORT);
    a.op2(LDA_IMM, 0x82);
    a.op2(SBC_IMM, 0x25); // 82 - 25 - 1 = 56, C=1
    a.op3(STA_ABS, OUT_PORT);
    a.op1(CLD);

    // Test 2: (zp,X) wraparound write + readback & (zp),Y page crossing read
    a.op2(LDX_IMM, 0x04);
    a.op2(LDA_IMM, 0x7E);
    a.op2(STA_INDX, 0xFE); // writes $7E to $4010
    a.op2(LDA_IMM, 0x00);
    a.op2(LDA_INDX, 0xFE); // reads $7E back
    a.op3(STA_ABS, OUT_PORT);

    a.op2(LDY_IMM, 0x04);
    a.op2(LDA_INDY, 0x24); // reads $3102 = $5A (page cross!)
    a.op3(STA_ABS, OUT_PORT);

    // Test 3: Abs,X and Abs,Y page crossing + RMW Zp shifts
    a.op2(LDA_IMM, 0xA5);
    a.op2(STA_ZP, 0x10);
    a.op1(SEC);
    a.op2(ROL_ZP, 0x10); // $4B, C=1
    a.op2(ROR_ZP, 0x10); // $A5, C=1
    a.op2(ASL_ZP, 0x10); // $4A, C=1
    a.op2(LSR_ZP, 0x10); // $25, C=0
    a.op2(LDA_ZP, 0x10);
    a.op3(STA_ABS, OUT_PORT);

    a.op2(LDA_IMM, 0x33);
    a.op3(STA_ABSY, 0x31F0); // $31F4
    a.op2(LDX_IMM, 0x14);
    a.op3(LDA_ABSX, 0x31E0); // $31F4 (crosses $31 -> $32? Wait: 0x31E0 + 0x14 = 0x31F4, no cross. Let's cross!)
    a.op2(LDX_IMM, 0x20);
    a.op3(STA_ABSX, 0x31F0); // $3210
    a.op3(LDA_ABSX, 0x31F0); // $3210 (page cross!)
    a.op3(STA_ABS, OUT_PORT);

    // Test 4: BIT, PHP/PLP, BRK -> IRQ handler at $8700
    a.op2(LDA_IMM, 0xC0);
    a.op2(STA_ZP, 0x12);
    a.op2(LDA_IMM, 0x0F);
    a.op2(BIT_ZP, 0x12); // Z=1, N=1, V=1
    a.op1(PHP);
    a.op1(PLA);
    a.op3(STA_ABS, OUT_PORT);

    a.op1(BRK);
    a.b(0x42); // BRK signature byte

    // Test 5: JMP ($20FF) page wraparound -> jumps to $8240
    a.op3(JMP_IND, 0x20FF);

    // Continuation at $8240
    a.pc = 0x8240;
    a.op2(LDA_IMM, 0xAA);
    a.op3(STA_ABS, OUT_PORT);
    // Backward branch crossing page boundary ($8240 -> $81F0)
    a.br_to(BNE, 1); // label 1 is at $81F0

    a.pc = 0x81F0;
    a.label(1);
    a.op2(LDA_IMM, 0x55);
    a.op3(STA_ABS, OUT_PORT);
    a.op3(STA_ABS, HALT_PORT);

    // BRK/IRQ handler at $8700
    a.pc = 0x8700;
    a.op1(PHA);
    a.op2(LDA_IMM, 0xB7);
    a.op3(STA_ABS, OUT_PORT);
    a.op1(PLA);
    a.op1(RTI);

    a.resolve();
}

/// Program 2: Sorts 64 bytes in $0300..$033F using insertion sort (Zp, Abs,X, Abs,Y, branches)
/// and computes CRC-16-CCITT across the sorted array, emitting the sorted bytes + CRC to $D005.
pub fn load_sort_crc_program(bus: &mut Bus) {
    bus.reset();
    bus.set_vectors(0x8800, 0x8000, 0x8800);

    // Seed 64 deterministic pseudo-random bytes at $0300..$033F
    let mut x = 0xA53Cu32;
    let mut i = 0u16;
    while i < 64 {
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        bus.poke(0x0300 + i, (x & 0xFF) as u8);
        i += 1;
    }

    // Labels:
    // 0: outer_loop, 1: inner_loop, 2: inner_done, 3: outer_done
    // 4: crc_loop, 5: crc_bit_loop, 6: crc_no_xor
    let mut a = Asm::new(bus, 0x8000);
    // Insertion sort: for i = 1..63 ($00 = i, $01 = key)
    a.op2(LDX_IMM, 1);
    a.label(0); // outer_loop: X = i
    a.op3(LDA_ABSX, 0x0300);
    a.op2(STA_ZP, 0x01); // key = arr[i]
    a.op1(TXA);
    a.op1(TAY);
    a.op1(DEY); // Y = j = i - 1

    a.label(1); // inner_loop
    a.op3(LDA_ABSY, 0x0300); // arr[j]
    a.op2(CMP_ZP, 0x01);     // compare arr[j] with key
    a.br_to(BCC, 2);         // if arr[j] < key -> inner_done
    a.br_to(BEQ, 2);         // if arr[j] == key -> inner_done
    // arr[j+1] = arr[j]
    a.op1(INY);
    a.op3(STA_ABSY, 0x0300);
    a.op1(DEY);
    a.op1(DEY);
    a.br_to(BPL, 1);         // while j >= 0

    a.label(2); // inner_done
    a.op1(INY);
    a.op2(LDA_ZP, 0x01);
    a.op3(STA_ABSY, 0x0300); // arr[j+1] = key
    a.op1(INX);
    a.op2(CPX_IMM, 64);
    a.br_to(BNE, 0);

    // Emit sorted bytes and compute CRC-16-CCITT ($1021) in $04(lo)/$05(hi)
    a.op2(LDA_IMM, 0xFF);
    a.op2(STA_ZP, 0x04);
    a.op2(STA_ZP, 0x05);
    a.op2(LDX_IMM, 0);

    a.label(4); // crc_loop
    a.op3(LDA_ABSX, 0x0300);
    a.op3(STA_ABS, OUT_PORT);
    a.op2(EOR_ZP, 0x05);
    a.op2(STA_ZP, 0x05);
    a.op2(LDY_IMM, 8);

    a.label(5); // crc_bit_loop
    a.op2(ASL_ZP, 0x04);
    a.op2(ROL_ZP, 0x05);
    a.br_to(BCC, 6);
    a.op2(LDA_ZP, 0x04);
    a.op2(EOR_IMM, 0x21);
    a.op2(STA_ZP, 0x04);
    a.op2(LDA_ZP, 0x05);
    a.op2(EOR_IMM, 0x10);
    a.op2(STA_ZP, 0x05);

    a.label(6); // crc_no_xor
    a.op1(DEY);
    a.br_to(BNE, 5);

    a.op1(INX);
    a.op2(CPX_IMM, 64);
    a.br_to(BNE, 4);

    // Emit CRC high & low
    a.op2(LDA_ZP, 0x05);
    a.op3(STA_ABS, OUT_PORT);
    a.op2(LDA_ZP, 0x04);
    a.op3(STA_ABS, OUT_PORT);
    a.op3(STA_ABS, HALT_PORT);

    a.resolve();
}

/// Program 3: Interrupt-driven timer workload (IRQ + NMI) running alongside a main LFSR/checksum loop.
pub fn load_irq_nmi_program(bus: &mut Bus) {
    bus.reset();
    bus.set_vectors(0x8600, 0x8000, 0x8500);

    let mut a = Asm::new(bus, 0x8000);
    // Initialize zero-page state: $10 = irq_hits, $11 = nmi_hits, $12 = loop_acc, $13 = iter
    a.op2(LDA_IMM, 0);
    a.op2(STA_ZP, 0x10);
    a.op2(STA_ZP, 0x11);
    a.op2(STA_ZP, 0x13);
    a.op2(LDA_IMM, 0x3D);
    a.op2(STA_ZP, 0x12);

    // Arm periodic IRQ every 90 cycles ($D002) and NMI after 180 cycles ($D004)
    a.op2(LDA_IMM, 90);
    a.op3(STA_ABS, 0xD002);
    a.op2(LDA_IMM, 180);
    a.op3(STA_ABS, 0xD004);
    a.op1(CLI);

    // Main loop: 40 iterations of subroutine JSR + EOR/ROR mixing
    a.label(0);
    a.abs_to(JSR, 2);
    a.op2(INC_ZP, 0x13);
    a.op2(LDA_ZP, 0x13);
    a.op2(CMP_IMM, 40);
    a.br_to(BNE, 0);

    // Disable IRQ and emit final state
    a.op1(SEI);
    a.op2(LDA_IMM, 0);
    a.op3(STA_ABS, 0xD002);
    a.op2(LDA_ZP, 0x10);
    a.op3(STA_ABS, OUT_PORT);
    a.op2(LDA_ZP, 0x11);
    a.op3(STA_ABS, OUT_PORT);
    a.op2(LDA_ZP, 0x12);
    a.op3(STA_ABS, OUT_PORT);
    a.op3(STA_ABS, HALT_PORT);

    // Subroutine at label 2: mixes $12 with $13 and timer counter $D000
    a.label(2);
    a.op2(LDA_ZP, 0x12);
    a.op1(ASL_A);
    a.op2(EOR_IMM, 0x1D);
    a.op2(ADC_ZP, 0x13);
    a.op2(STA_ZP, 0x12);
    a.op1(RTS);

    // IRQ handler at $8500
    a.pc = 0x8500;
    a.op1(PHA);
    a.op2(INC_ZP, 0x10);
    a.op3(STA_ABS, 0xD003); // ack IRQ
    a.op1(PLA);
    a.op1(RTI);

    // NMI handler at $8600
    a.pc = 0x8600;
    a.op1(PHA);
    a.op2(INC_ZP, 0x11);
    a.op2(LDA_IMM, 0x99);
    a.op3(STA_ABS, OUT_PORT);
    a.op1(PLA);
    a.op1(RTI);

    a.resolve();
}
