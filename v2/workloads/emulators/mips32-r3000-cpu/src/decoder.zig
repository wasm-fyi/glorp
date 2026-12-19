pub const OpKind = enum(u8) {
    // SPECIAL (op == 0)
    sll,
    srl,
    sra,
    sllv,
    srlv,
    srav,
    jr,
    jalr,
    syscall,
    break_op,
    mfhi,
    mthi,
    mflo,
    mtlo,
    mult,
    multu,
    div,
    divu,
    add,
    addu,
    sub,
    subu,
    and_op,
    or_op,
    xor_op,
    nor_op,
    slt,
    sltu,
    // REGIMM (op == 1)
    bltz,
    bgez,
    bltzal,
    bgezal,
    // Primary opcodes
    j,
    jal,
    beq,
    bne,
    blez,
    bgtz,
    addi,
    addiu,
    slti,
    sltiu,
    andi,
    ori,
    xori,
    lui,
    // COP0 (op == 16)
    mfc0,
    mtc0,
    rfe,
    // Loads & Stores
    lb,
    lh,
    lwl,
    lw,
    lbu,
    lhu,
    lwr,
    sb,
    sh,
    swl,
    sw,
    swr,
    // Invalid / Coprocessor unusable
    reserved,
    cop_unusable,
};

pub const DecodedInst = struct {
    raw: u32,
    kind: OpKind,
    op: u6,
    rs: u5,
    rt: u5,
    rd: u5,
    shamt: u5,
    funct: u6,
    imm16: u16,
    simm32: u32,
    target26: u26,
    reads_rs: bool,
    reads_rt: bool,
    writes_reg: u5,
    is_load: bool,
    is_branch: bool,
    cop_id: u2,
};

pub fn decode(raw: u32) DecodedInst {
    const op: u6 = @truncate(raw >> 26);
    const rs: u5 = @truncate(raw >> 21);
    const rt: u5 = @truncate(raw >> 16);
    const rd: u5 = @truncate(raw >> 11);
    const shamt: u5 = @truncate(raw >> 6);
    const funct: u6 = @truncate(raw);
    const imm16: u16 = @truncate(raw);
    // Explicit 16-bit sign-extension to i32 then bitcast to u32
    const simm32: u32 = @bitCast(@as(i32, @as(i16, @bitCast(imm16))));
    const target26: u26 = @truncate(raw);

    var d = DecodedInst{
        .raw = raw,
        .kind = .reserved,
        .op = op,
        .rs = rs,
        .rt = rt,
        .rd = rd,
        .shamt = shamt,
        .funct = funct,
        .imm16 = imm16,
        .simm32 = simm32,
        .target26 = target26,
        .reads_rs = false,
        .reads_rt = false,
        .writes_reg = 0,
        .is_load = false,
        .is_branch = false,
        .cop_id = 0,
    };

    switch (op) {
        0 => switch (funct) {
            0x00 => {
                d.kind = .sll;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x02 => {
                d.kind = .srl;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x03 => {
                d.kind = .sra;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x04 => {
                d.kind = .sllv;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x06 => {
                d.kind = .srlv;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x07 => {
                d.kind = .srav;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x08 => {
                d.kind = .jr;
                d.reads_rs = true;
                d.is_branch = true;
            },
            0x09 => {
                d.kind = .jalr;
                d.reads_rs = true;
                d.writes_reg = rd;
                d.is_branch = true;
            },
            0x0C => d.kind = .syscall,
            0x0D => d.kind = .break_op,
            0x10 => {
                d.kind = .mfhi;
                d.writes_reg = rd;
            },
            0x11 => {
                d.kind = .mthi;
                d.reads_rs = true;
            },
            0x12 => {
                d.kind = .mflo;
                d.writes_reg = rd;
            },
            0x13 => {
                d.kind = .mtlo;
                d.reads_rs = true;
            },
            0x18 => {
                d.kind = .mult;
                d.reads_rs = true;
                d.reads_rt = true;
            },
            0x19 => {
                d.kind = .multu;
                d.reads_rs = true;
                d.reads_rt = true;
            },
            0x1A => {
                d.kind = .div;
                d.reads_rs = true;
                d.reads_rt = true;
            },
            0x1B => {
                d.kind = .divu;
                d.reads_rs = true;
                d.reads_rt = true;
            },
            0x20 => {
                d.kind = .add;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x21 => {
                d.kind = .addu;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x22 => {
                d.kind = .sub;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x23 => {
                d.kind = .subu;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x24 => {
                d.kind = .and_op;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x25 => {
                d.kind = .or_op;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x26 => {
                d.kind = .xor_op;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x27 => {
                d.kind = .nor_op;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x2A => {
                d.kind = .slt;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            0x2B => {
                d.kind = .sltu;
                d.reads_rs = true;
                d.reads_rt = true;
                d.writes_reg = rd;
            },
            else => d.kind = .reserved,
        },
        1 => switch (rt) {
            0x00 => {
                d.kind = .bltz;
                d.reads_rs = true;
                d.is_branch = true;
            },
            0x01 => {
                d.kind = .bgez;
                d.reads_rs = true;
                d.is_branch = true;
            },
            0x10 => {
                d.kind = .bltzal;
                d.reads_rs = true;
                d.writes_reg = 31;
                d.is_branch = true;
            },
            0x11 => {
                d.kind = .bgezal;
                d.reads_rs = true;
                d.writes_reg = 31;
                d.is_branch = true;
            },
            else => d.kind = .reserved,
        },
        0x02 => {
            d.kind = .j;
            d.is_branch = true;
        },
        0x03 => {
            d.kind = .jal;
            d.writes_reg = 31;
            d.is_branch = true;
        },
        0x04 => {
            d.kind = .beq;
            d.reads_rs = true;
            d.reads_rt = true;
            d.is_branch = true;
        },
        0x05 => {
            d.kind = .bne;
            d.reads_rs = true;
            d.reads_rt = true;
            d.is_branch = true;
        },
        0x06 => {
            d.kind = .blez;
            d.reads_rs = true;
            d.is_branch = true;
        },
        0x07 => {
            d.kind = .bgtz;
            d.reads_rs = true;
            d.is_branch = true;
        },
        0x08 => {
            d.kind = .addi;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x09 => {
            d.kind = .addiu;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0A => {
            d.kind = .slti;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0B => {
            d.kind = .sltiu;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0C => {
            d.kind = .andi;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0D => {
            d.kind = .ori;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0E => {
            d.kind = .xori;
            d.reads_rs = true;
            d.writes_reg = rt;
        },
        0x0F => {
            d.kind = .lui;
            d.writes_reg = rt;
        },
        0x10 => {
            d.cop_id = 0;
            if ((rs & 0x10) != 0 and funct == 0x10) {
                d.kind = .rfe;
            } else if (rs == 0x00) {
                d.kind = .mfc0;
                d.writes_reg = rt;
                d.is_load = true; // COP0 MFC0 has a 1-cycle load delay slot on R3000A!
            } else if (rs == 0x04) {
                d.kind = .mtc0;
                d.reads_rt = true;
            } else {
                d.kind = .reserved;
            }
        },
        0x11, 0x12, 0x13 => {
            d.kind = .cop_unusable;
            d.cop_id = @truncate(op - 0x10);
        },
        0x20 => {
            d.kind = .lb;
            d.reads_rs = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x21 => {
            d.kind = .lh;
            d.reads_rs = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x22 => {
            d.kind = .lwl;
            d.reads_rs = true;
            d.reads_rt = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x23 => {
            d.kind = .lw;
            d.reads_rs = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x24 => {
            d.kind = .lbu;
            d.reads_rs = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x25 => {
            d.kind = .lhu;
            d.reads_rs = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x26 => {
            d.kind = .lwr;
            d.reads_rs = true;
            d.reads_rt = true;
            d.writes_reg = rt;
            d.is_load = true;
        },
        0x28 => {
            d.kind = .sb;
            d.reads_rs = true;
            d.reads_rt = true;
        },
        0x29 => {
            d.kind = .sh;
            d.reads_rs = true;
            d.reads_rt = true;
        },
        0x2A => {
            d.kind = .swl;
            d.reads_rs = true;
            d.reads_rt = true;
        },
        0x2B => {
            d.kind = .sw;
            d.reads_rs = true;
            d.reads_rt = true;
        },
        0x2E => {
            d.kind = .swr;
            d.reads_rs = true;
            d.reads_rt = true;
        },
        else => d.kind = .reserved,
    }
    return d;
}
