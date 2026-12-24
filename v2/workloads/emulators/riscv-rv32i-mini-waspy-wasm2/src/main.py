def enc_i(imm: int, rs1: int, funct3: int, rd: int, opcode: int) -> int:
    # Compact 31-bit safe packing: imm12 in bits 19..30, rs1 in 15..18? Use imm11 (0..2047) in bits 20..30
    return ((imm & 2047) << 20) | ((rs1 & 31) << 15) | ((funct3 & 7) << 12) | ((rd & 31) << 7) | (opcode & 127)


def enc_r(funct7: int, rs2: int, rs1: int, funct3: int, rd: int, opcode: int) -> int:
    return (
        ((funct7 & 63) << 25)
        | ((rs2 & 31) << 20)
        | ((rs1 & 31) << 15)
        | ((funct3 & 7) << 12)
        | ((rd & 31) << 7)
        | (opcode & 127)
    )


def enc_s(imm: int, rs2: int, rs1: int, funct3: int, opcode: int) -> int:
    hi: int = (imm >> 5) & 63
    lo: int = imm & 31
    return (hi << 25) | ((rs2 & 31) << 20) | ((rs1 & 31) << 15) | ((funct3 & 7) << 12) | (lo << 7) | (opcode & 127)


REGS: list[int] = [0] * 32
RAM: list[int] = [0] * 512
ROM: list[int] = [0] * 32


def benchmark() -> int:
    regs: list[int] = REGS
    ram: list[int] = RAM
    rom: list[int] = ROM

    i: int = 0
    while i < 32:
        regs[i] = 0
        rom[i] = 0
        i = i + 1
    i = 256
    while i < 512:
        ram[i] = 0
        i = i + 1

    # Populate scratch RAM words (representing a 16 KiB address space mapped via (addr >> 2) & 511)
    i = 0
    while i < 256:
        ram[i] = (i * 173 + 29) & 65535
        i = i + 1

    # Compact RV32I loop over 128 words:
    # x1 = ptr (0), x2 = limit (512 bytes = 128 words), x3 = sum, x4 = xor_acc
    rom[0] = enc_i(0, 0, 0, 1, 19)          # ADDI x1, x0, 0
    rom[1] = enc_i(512, 0, 0, 2, 19)        # ADDI x2, x0, 512
    rom[2] = enc_i(0, 0, 0, 3, 19)          # ADDI x3, x0, 0
    rom[3] = enc_i(17, 0, 0, 4, 19)         # ADDI x4, x0, 17
    rom[4] = enc_i(0, 1, 2, 5, 3)           # LW   x5, 0(x1)
    rom[5] = enc_r(0, 5, 3, 0, 3, 51)       # ADD  x3, x3, x5
    rom[6] = enc_r(0, 5, 4, 4, 4, 51)       # XOR  x4, x4, x5
    rom[7] = enc_i(3, 4, 1, 6, 19)          # SLLI x6, x4, 3
    rom[8] = enc_r(0, 6, 3, 0, 7, 51)       # ADD  x7, x3, x6
    rom[9] = enc_s(512, 7, 1, 2, 35)        # SW   x7, 512(x1)
    rom[10] = enc_i(4, 1, 0, 1, 19)         # ADDI x1, x1, 4
    rom[11] = enc_r(0, 2, 1, 2, 8, 51)      # SLT  x8, x1, x2
    # Pseudo-branch opcode 99 with custom signed word offset in imm12 for compact RV32I step
    rom[12] = enc_i(2040, 8, 1, 0, 99)      # BNE  x8, x0, -8 (back to rom[4])
    rom[13] = 0                             # HALT

    pc: int = 0
    cycles: int = 0
    while cycles < 2000:
        ins: int = rom[(pc >> 2) & 31]
        if ins == 0:
            break
        opcode: int = ins & 127
        rd: int = (ins >> 7) & 31
        funct3: int = (ins >> 12) & 7
        rs1: int = (ins >> 15) & 31
        rs2: int = (ins >> 20) & 31
        next_pc: int = pc + 4

        if opcode == 19:  # OP-IMM
            imm: int = (ins >> 20) & 2047
            if (imm & 1024) != 0:
                imm = imm - 2048
            if funct3 == 0:
                regs[rd] = (regs[rs1] + imm) & 16777215
            elif funct3 == 1:
                regs[rd] = ((regs[rs1] & 1048575) << (imm & 7)) & 16777215
        elif opcode == 51:  # OP
            if funct3 == 0:
                regs[rd] = (regs[rs1] + regs[rs2]) & 16777215
            elif funct3 == 4:
                regs[rd] = (regs[rs1] ^ regs[rs2]) & 16777215
            elif funct3 == 2:
                regs[rd] = 1 if regs[rs1] < regs[rs2] else 0
        elif opcode == 3:  # LW
            imm2: int = (ins >> 20) & 2047
            if (imm2 & 1024) != 0:
                imm2 = imm2 - 2048
            addr: int = (regs[rs1] + imm2) & 16383
            regs[rd] = ram[(addr >> 2) & 511]
        elif opcode == 35:  # SW
            simm: int = (((ins >> 25) & 63) << 5) | ((ins >> 7) & 31)
            if (simm & 1024) != 0:
                simm = simm - 2048
            addr2: int = (regs[rs1] + simm) & 16383
            ram[(addr2 >> 2) & 511] = regs[rs2]
        elif opcode == 99:  # BRANCH
            off: int = (ins >> 20) & 2047
            if (off & 1024) != 0:
                off = off - 2048
            if regs[rs1] != regs[rs2]:
                next_pc = pc + (off << 2)

        regs[0] = 0
        pc = next_pc
        cycles = cycles + 1

    checksum: int = (cycles * 17 + regs[3] + regs[4]) % 16777213
    i = 128
    while i < 256:
        checksum = (checksum * 31 + (ram[i] & 65535)) % 16777213
        i = i + 1
    return checksum
