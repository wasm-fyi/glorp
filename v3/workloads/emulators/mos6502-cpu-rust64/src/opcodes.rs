#[derive(Copy, Clone, Eq, PartialEq)]
pub enum AddrMode {
    Imp,
    Acc,
    Imm,
    Zp,
    ZpX,
    ZpY,
    Rel,
    Abs,
    AbsX,
    AbsY,
    Ind,
    IndX,
    IndY,
}

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum Mnemonic {
    Adc, And, Asl, Bcc, Bcs, Beq, Bit, Bmi, Bne, Bpl, Brk, Bvc, Bvs,
    Clc, Cld, Cli, Clv, Cmp, Cpx, Cpy, Dec, Dex, Dey, Eor, Inc, Inx,
    Iny, Jmp, Jsr, Lda, Ldx, Ldy, Lsr, Nop, Ora, Pha, Php, Pla, Plp,
    Rol, Ror, Rti, Rts, Sbc, Sec, Sed, Sei, Sta, Stx, Sty, Tax, Tay,
    Tsx, Txa, Txs, Tya, Ill,
}

#[derive(Copy, Clone)]
pub struct OpcodeInfo {
    pub mn: Mnemonic,
    pub mode: AddrMode,
    pub page_cross: bool,
}

const fn op(mn: Mnemonic, mode: AddrMode, page_cross: bool) -> OpcodeInfo {
    OpcodeInfo { mn, mode, page_cross }
}

const ILL: OpcodeInfo = op(Mnemonic::Ill, AddrMode::Imp, false);

pub static OPCODES: [OpcodeInfo; 256] = {
    use AddrMode::*;
    use Mnemonic::*;
    let mut t = [ILL; 256];

    // 0x00..0x0F
    t[0x00] = op(Brk, Imp, false);
    t[0x01] = op(Ora, IndX, false);
    t[0x05] = op(Ora, Zp, false);
    t[0x06] = op(Asl, Zp, false);
    t[0x08] = op(Php, Imp, false);
    t[0x09] = op(Ora, Imm, false);
    t[0x0A] = op(Asl, Acc, false);
    t[0x0D] = op(Ora, Abs, false);
    t[0x0E] = op(Asl, Abs, false);

    // 0x10..0x1F
    t[0x10] = op(Bpl, Rel, true);
    t[0x11] = op(Ora, IndY, true);
    t[0x15] = op(Ora, ZpX, false);
    t[0x16] = op(Asl, ZpX, false);
    t[0x18] = op(Clc, Imp, false);
    t[0x19] = op(Ora, AbsY, true);
    t[0x1D] = op(Ora, AbsX, true);
    t[0x1E] = op(Asl, AbsX, false);

    // 0x20..0x2F
    t[0x20] = op(Jsr, Abs, false);
    t[0x21] = op(And, IndX, false);
    t[0x24] = op(Bit, Zp, false);
    t[0x25] = op(And, Zp, false);
    t[0x26] = op(Rol, Zp, false);
    t[0x28] = op(Plp, Imp, false);
    t[0x29] = op(And, Imm, false);
    t[0x2A] = op(Rol, Acc, false);
    t[0x2C] = op(Bit, Abs, false);
    t[0x2D] = op(And, Abs, false);
    t[0x2E] = op(Rol, Abs, false);

    // 0x30..0x3F
    t[0x30] = op(Bmi, Rel, true);
    t[0x31] = op(And, IndY, true);
    t[0x35] = op(And, ZpX, false);
    t[0x36] = op(Rol, ZpX, false);
    t[0x38] = op(Sec, Imp, false);
    t[0x39] = op(And, AbsY, true);
    t[0x3D] = op(And, AbsX, true);
    t[0x3E] = op(Rol, AbsX, false);

    // 0x40..0x4F
    t[0x40] = op(Rti, Imp, false);
    t[0x41] = op(Eor, IndX, false);
    t[0x45] = op(Eor, Zp, false);
    t[0x46] = op(Lsr, Zp, false);
    t[0x48] = op(Pha, Imp, false);
    t[0x49] = op(Eor, Imm, false);
    t[0x4A] = op(Lsr, Acc, false);
    t[0x4C] = op(Jmp, Abs, false);
    t[0x4D] = op(Eor, Abs, false);
    t[0x4E] = op(Lsr, Abs, false);

    // 0x50..0x5F
    t[0x50] = op(Bvc, Rel, true);
    t[0x51] = op(Eor, IndY, true);
    t[0x55] = op(Eor, ZpX, false);
    t[0x56] = op(Lsr, ZpX, false);
    t[0x58] = op(Cli, Imp, false);
    t[0x59] = op(Eor, AbsY, true);
    t[0x5D] = op(Eor, AbsX, true);
    t[0x5E] = op(Lsr, AbsX, false);

    // 0x60..0x6F
    t[0x60] = op(Rts, Imp, false);
    t[0x61] = op(Adc, IndX, false);
    t[0x65] = op(Adc, Zp, false);
    t[0x66] = op(Ror, Zp, false);
    t[0x68] = op(Pla, Imp, false);
    t[0x69] = op(Adc, Imm, false);
    t[0x6A] = op(Ror, Acc, false);
    t[0x6C] = op(Jmp, Ind, false);
    t[0x6D] = op(Adc, Abs, false);
    t[0x6E] = op(Ror, Abs, false);

    // 0x70..0x7F
    t[0x70] = op(Bvs, Rel, true);
    t[0x71] = op(Adc, IndY, true);
    t[0x75] = op(Adc, ZpX, false);
    t[0x76] = op(Ror, ZpX, false);
    t[0x78] = op(Sei, Imp, false);
    t[0x79] = op(Adc, AbsY, true);
    t[0x7D] = op(Adc, AbsX, true);
    t[0x7E] = op(Ror, AbsX, false);

    // 0x80..0x8F
    t[0x81] = op(Sta, IndX, false);
    t[0x84] = op(Sty, Zp, false);
    t[0x85] = op(Sta, Zp, false);
    t[0x86] = op(Stx, Zp, false);
    t[0x88] = op(Dey, Imp, false);
    t[0x8A] = op(Txa, Imp, false);
    t[0x8C] = op(Sty, Abs, false);
    t[0x8D] = op(Sta, Abs, false);
    t[0x8E] = op(Stx, Abs, false);

    // 0x90..0x9F
    t[0x90] = op(Bcc, Rel, true);
    t[0x91] = op(Sta, IndY, false);
    t[0x94] = op(Sty, ZpX, false);
    t[0x95] = op(Sta, ZpX, false);
    t[0x96] = op(Stx, ZpY, false);
    t[0x98] = op(Tya, Imp, false);
    t[0x99] = op(Sta, AbsY, false);
    t[0x9A] = op(Txs, Imp, false);
    t[0x9D] = op(Sta, AbsX, false);

    // 0xA0..0xAF
    t[0xA0] = op(Ldy, Imm, false);
    t[0xA1] = op(Lda, IndX, false);
    t[0xA2] = op(Ldx, Imm, false);
    t[0xA4] = op(Ldy, Zp, false);
    t[0xA5] = op(Lda, Zp, false);
    t[0xA6] = op(Ldx, Zp, false);
    t[0xA8] = op(Tay, Imp, false);
    t[0xA9] = op(Lda, Imm, false);
    t[0xAA] = op(Tax, Imp, false);
    t[0xAC] = op(Ldy, Abs, false);
    t[0xAD] = op(Lda, Abs, false);
    t[0xAE] = op(Ldx, Abs, false);

    // 0xB0..0xBF
    t[0xB0] = op(Bcs, Rel, true);
    t[0xB1] = op(Lda, IndY, true);
    t[0xB4] = op(Ldy, ZpX, false);
    t[0xB5] = op(Lda, ZpX, false);
    t[0xB6] = op(Ldx, ZpY, false);
    t[0xB8] = op(Clv, Imp, false);
    t[0xB9] = op(Lda, AbsY, true);
    t[0xBA] = op(Tsx, Imp, false);
    t[0xBC] = op(Ldy, AbsX, true);
    t[0xBD] = op(Lda, AbsX, true);
    t[0xBE] = op(Ldx, AbsY, true);

    // 0xC0..0xCF
    t[0xC0] = op(Cpy, Imm, false);
    t[0xC1] = op(Cmp, IndX, false);
    t[0xC4] = op(Cpy, Zp, false);
    t[0xC5] = op(Cmp, Zp, false);
    t[0xC6] = op(Dec, Zp, false);
    t[0xC8] = op(Iny, Imp, false);
    t[0xC9] = op(Cmp, Imm, false);
    t[0xCA] = op(Dex, Imp, false);
    t[0xCC] = op(Cpy, Abs, false);
    t[0xCD] = op(Cmp, Abs, false);
    t[0xCE] = op(Dec, Abs, false);

    // 0xD0..0xDF
    t[0xD0] = op(Bne, Rel, true);
    t[0xD1] = op(Cmp, IndY, true);
    t[0xD5] = op(Cmp, ZpX, false);
    t[0xD6] = op(Dec, ZpX, false);
    t[0xD8] = op(Cld, Imp, false);
    t[0xD9] = op(Cmp, AbsY, true);
    t[0xDD] = op(Cmp, AbsX, true);
    t[0xDE] = op(Dec, AbsX, false);

    // 0xE0..0xEF
    t[0xE0] = op(Cpx, Imm, false);
    t[0xE1] = op(Sbc, IndX, false);
    t[0xE4] = op(Cpx, Zp, false);
    t[0xE5] = op(Sbc, Zp, false);
    t[0xE6] = op(Inc, Zp, false);
    t[0xE8] = op(Inx, Imp, false);
    t[0xE9] = op(Sbc, Imm, false);
    t[0xEA] = op(Nop, Imp, false);
    t[0xEC] = op(Cpx, Abs, false);
    t[0xED] = op(Sbc, Abs, false);
    t[0xEE] = op(Inc, Abs, false);

    // 0xF0..0xFF
    t[0xF0] = op(Beq, Rel, true);
    t[0xF1] = op(Sbc, IndY, true);
    t[0xF5] = op(Sbc, ZpX, false);
    t[0xF6] = op(Inc, ZpX, false);
    t[0xF8] = op(Sed, Imp, false);
    t[0xF9] = op(Sbc, AbsY, true);
    t[0xFD] = op(Sbc, AbsX, true);
    t[0xFE] = op(Inc, AbsX, false);

    t
};
