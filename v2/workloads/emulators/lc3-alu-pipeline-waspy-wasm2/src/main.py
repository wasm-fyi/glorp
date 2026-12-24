def sext(val: int, bits: int) -> int:
    sign_bit: int = 1 << (bits - 1)
    if (val & sign_bit) != 0:
        return val - (1 << bits)
    return val


def benchmark() -> int:
    regs: list[int] = [0] * 8
    mem: list[int] = [0] * 256

    # Populate data table at mem[64..127]
    i: int = 0
    while i < 64:
        mem[64 + i] = ((i * 37 + 11) ^ (i << 2)) & 65535
        i = i + 1

    # Assemble deterministic LC-3 program at mem[0..15]:
    # 0: LEA R1, +63  -> R1 = 64 (base of array)
    # 1: AND R2, R2, #0 -> R2 = 0 (sum)
    # 2: AND R3, R3, #0 -> R3 = 0 (xor acc)
    # 3: ADD R4, R2, #15 -> R4 = 15
    # 4: ADD R4, R4, #15 -> R4 = 30
    # 5: ADD R4, R4, #15 -> R4 = 45
    # 6: ADD R4, R4, #15 -> R4 = 60 (loop count)
    # 7: LDR R0, R1, #0  -> R0 = mem[R1]
    # 8: ADD R2, R2, R0  -> R2 += R0
    # 9: NOT R5, R0      -> R5 = ~R0
    # 10: AND R5, R5, R2 -> R5 = (~R0) & R2
    # 11: ADD R3, R3, R5 -> R3 += R5
    # 12: STR R3, R1, #64 -> store back (offset +16 instead of 64 since 6-bit signed)
    # 13: ADD R1, R1, #1 -> R1++
    # 14: ADD R4, R4, #-1 -> R4--
    # 15: BRp -9 -> branch to 7 if positive
    # 16: HALT (0xF025)
    mem[0] = (14 << 12) | (1 << 9) | 63
    mem[1] = (5 << 12) | (2 << 9) | (2 << 6) | 32 | 0
    mem[2] = (5 << 12) | (3 << 9) | (3 << 6) | 32 | 0
    mem[3] = (1 << 12) | (4 << 9) | (2 << 6) | 32 | 15
    mem[4] = (1 << 12) | (4 << 9) | (4 << 6) | 32 | 15
    mem[5] = (1 << 12) | (4 << 9) | (4 << 6) | 32 | 15
    mem[6] = (1 << 12) | (4 << 9) | (4 << 6) | 32 | 15
    mem[7] = (6 << 12) | (0 << 9) | (1 << 6) | 0
    mem[8] = (1 << 12) | (2 << 9) | (2 << 6) | 0
    mem[9] = (9 << 12) | (5 << 9) | (0 << 6) | 63
    mem[10] = (5 << 12) | (5 << 9) | (5 << 6) | 2
    mem[11] = (1 << 12) | (3 << 9) | (3 << 6) | 5
    mem[12] = (7 << 12) | (3 << 9) | (1 << 6) | 16
    mem[13] = (1 << 12) | (1 << 9) | (1 << 6) | 32 | 1
    mem[14] = (1 << 12) | (4 << 9) | (4 << 6) | 32 | 31
    mem[15] = (0 << 12) | (1 << 9) | (512 - 9)
    mem[16] = 61477

    # Run 4 passes with rotated initial data
    pass_idx: int = 0
    total_cycles: int = 0
    checksum: int = 0
    while pass_idx < 4:
        pc: int = 0
        cond: int = 2  # 4=N, 2=Z, 1=P
        steps: int = 0
        while steps < 1000:
            instr: int = mem[pc & 255]
            pc = (pc + 1) & 255
            op: int = (instr >> 12) & 15
            if op == 15:
                break
            dr: int = (instr >> 9) & 7
            sr1: int = (instr >> 6) & 7
            val: int = 0
            set_cc: int = 0
            if op == 1:  # ADD
                if (instr & 32) != 0:
                    val = (regs[sr1] + sext(instr & 31, 5)) & 65535
                else:
                    val = (regs[sr1] + regs[instr & 7]) & 65535
                regs[dr] = val
                set_cc = 1
            elif op == 5:  # AND
                if (instr & 32) != 0:
                    val = regs[sr1] & (sext(instr & 31, 5) & 65535)
                else:
                    val = regs[sr1] & regs[instr & 7]
                regs[dr] = val
                set_cc = 1
            elif op == 9:  # NOT
                val = (~regs[sr1]) & 65535
                regs[dr] = val
                set_cc = 1
            elif op == 14:  # LEA
                val = (pc + sext(instr & 511, 9)) & 255
                regs[dr] = val
                set_cc = 1
            elif op == 6:  # LDR
                addr: int = (regs[sr1] + sext(instr & 63, 6)) & 255
                val = mem[addr]
                regs[dr] = val
                set_cc = 1
            elif op == 7:  # STR
                addr2: int = (regs[sr1] + sext(instr & 63, 6)) & 255
                mem[addr2] = regs[dr]
            elif op == 0:  # BR
                if (dr & cond) != 0:
                    pc = (pc + sext(instr & 511, 9)) & 255
            if set_cc == 1:
                if val == 0:
                    cond = 2
                elif (val & 32768) != 0:
                    cond = 4
                else:
                    cond = 1
            steps = steps + 1
        total_cycles = total_cycles + steps
        checksum = (checksum * 31 + regs[2] + regs[3] + cond) % 16777213
        pass_idx = pass_idx + 1

    return (checksum + total_cycles * 13) % 16777213
