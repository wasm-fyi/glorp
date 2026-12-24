OP: list[int] = [0] * 128
IMM: list[int] = [0] * 128
OUT_OP: list[int] = [0] * 128
OUT_IMM: list[int] = [0] * 128


def benchmark() -> int:
    # Bytecode ops: 1=PUSH imm, 2=POP, 3=ADD, 4=MUL, 5=SHL, 6=DUP, 7=NOP
    n: int = 128
    op: list[int] = OP
    imm: list[int] = IMM
    out_op: list[int] = OUT_OP
    out_imm: list[int] = OUT_IMM
    checksum: int = 0
    chunk: int = 0
    while chunk < 80:
        seed: int = 4447 + chunk * 997
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            r: int = (seed >> 8) & 15
            if r < 6:
                op[i] = 1
                imm[i] = (seed >> 10) & 7
            elif r < 9:
                op[i] = 2
                imm[i] = 0
            elif r < 12:
                op[i] = 3
                imm[i] = 0
            elif r < 14:
                op[i] = 4
                imm[i] = 0
            else:
                op[i] = 6
                imm[i] = 0
            i = i + 1
        rewrites: int = 0
        p: int = 0
        cur_n: int = n
        while p < 3:
            w: int = 0
            i = 0
            while i < cur_n:
                if i + 1 < cur_n and op[i] == 1 and op[i + 1] == 2:
                    # Redundant PUSH followed by POP -> eliminate both
                    rewrites = rewrites + 1
                    i = i + 2
                elif i + 1 < cur_n and op[i] == 1 and imm[i] == 0 and op[i + 1] == 3:
                    # PUSH 0; ADD -> identity eliminated
                    rewrites = rewrites + 1
                    i = i + 2
                elif i + 1 < cur_n and op[i] == 1 and imm[i] == 1 and op[i + 1] == 4:
                    # PUSH 1; MUL -> identity eliminated
                    rewrites = rewrites + 1
                    i = i + 2
                elif i + 1 < cur_n and op[i] == 1 and (imm[i] == 2 or imm[i] == 4) and op[i + 1] == 4:
                    # Strength reduction: PUSH 2/4; MUL -> PUSH 1/2; SHL
                    out_op[w] = 1
                    if imm[i] == 2:
                        out_imm[w] = 1
                    else:
                        out_imm[w] = 2
                    out_op[w + 1] = 5
                    out_imm[w + 1] = 0
                    w = w + 2
                    rewrites = rewrites + 1
                    i = i + 2
                elif i + 1 < cur_n and op[i] == 6 and op[i + 1] == 2:
                    # DUP; POP -> eliminate
                    rewrites = rewrites + 1
                    i = i + 2
                else:
                    out_op[w] = op[i]
                    out_imm[w] = imm[i]
                    w = w + 1
                    i = i + 1
            cur_n = w
            i = 0
            while i < cur_n:
                op[i] = out_op[i]
                imm[i] = out_imm[i]
                i = i + 1
            p = p + 1
        i = 0
        while i < cur_n:
            checksum = (checksum * 17 + op[i] * 11 + imm[i]) % 16777213
            i = i + 1
        checksum = (checksum * 29 + rewrites * 37 + cur_n) % 16777213
        chunk = chunk + 1
    return checksum & 0x7FFFFFFF
