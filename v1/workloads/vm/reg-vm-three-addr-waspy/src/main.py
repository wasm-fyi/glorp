def run_reg_vm(prog: list[int], n_inst: int, regs: list[int], mem: list[int]) -> int:
    # 3-address instructions packed as 4 ints: (op, dst, src1, src2)
    # 1=MOVI(dst,imm,0), 2=ADD, 3=SUB, 4=MUL, 5=AND, 6=XOR, 7=LOAD(dst,mem[r[s1]]),
    # 8=STORE(mem[r[dst]]=r[s1]), 9=BLT(if r[s1]<r[s2] pc=dst), 10=HALT
    pc: int = 0
    while pc < n_inst:
        off: int = pc * 4
        op: int = prog[off]
        d: int = prog[off + 1]
        s1: int = prog[off + 2]
        s2: int = prog[off + 3]
        pc = pc + 1
        if op == 1:
            regs[d] = s1
        elif op == 2:
            regs[d] = regs[s1] + regs[s2]
        elif op == 3:
            regs[d] = regs[s1] - regs[s2]
        elif op == 4:
            regs[d] = regs[s1] * regs[s2]
        elif op == 5:
            regs[d] = regs[s1] & regs[s2]
        elif op == 6:
            regs[d] = regs[s1] ^ regs[s2]
        elif op == 7:
            regs[d] = mem[regs[s1]]
        elif op == 8:
            mem[regs[d]] = regs[s1]
        elif op == 9:
            if regs[s1] < regs[s2]:
                pc = d
        elif op == 10:
            break
    return regs[0]


def benchmark() -> int:
    # Program: reduce mem[0..63] with affine mix and write running prefix back to mem
    # r0=acc, r1=idx, r2=limit(64), r3=1, r4=tmp_val, r5=31, r6=0xFFFF, r7=mix
    prog: list[int] = [
        1, 0, 17, 0,       # 0: r0 = 17
        1, 1, 0, 0,        # 1: r1 = 0
        1, 2, 64, 0,       # 2: r2 = 64
        1, 3, 1, 0,        # 3: r3 = 1
        1, 5, 31, 0,       # 4: r5 = 31
        1, 6, 65535, 0,    # 5: r6 = 65535
        # loop @ pc=6
        7, 4, 1, 0,        # 6: r4 = mem[r1]
        4, 7, 0, 5,        # 7: r7 = r0 * r5
        2, 7, 7, 4,        # 8: r7 = r7 + r4
        6, 7, 7, 1,        # 9: r7 = r7 ^ r1
        5, 0, 7, 6,        # 10: r0 = r7 & r6
        8, 1, 0, 0,        # 11: mem[r1] = r0
        2, 1, 1, 3,        # 12: r1 = r1 + 1
        9, 6, 1, 2,        # 13: if r1 < r2 goto 6
        10, 0, 0, 0,       # 14: halt
    ]
    regs: list[int] = [0] * 16
    mem: list[int] = [0] * 64

    seed: int = 21491
    i: int = 0
    while i < 64:
        seed = (seed * 1423 + 17209) & 0x7FFF
        mem[i] = seed & 1023
        i = i + 1

    checksum: int = 0
    rnd: int = 0
    while rnd < 48:
        res: int = run_reg_vm(prog, 15, regs, mem)
        checksum = (checksum * 29 + res + mem[rnd & 63]) % 16777213
        rnd = rnd + 1
    return checksum
