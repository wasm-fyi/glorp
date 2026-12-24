def run_forth(prog: list[int], entry: int, dstack: list[int], rstack: list[int], words: list[int]) -> int:
    # Opcodes: 1=LIT, 2=DUP, 3=SWAP, 4=OVER, 5=ADD, 6=SUB, 7=MUL, 8=MOD, 9=CALL(word_id), 10=RET, 11=HALT
    pc: int = entry
    dsp: int = 0
    rsp: int = 0
    while True:
        op: int = prog[pc]
        pc = pc + 1
        if op == 1:
            dstack[dsp] = prog[pc]
            dsp = dsp + 1
            pc = pc + 1
        elif op == 2:
            dstack[dsp] = dstack[dsp - 1]
            dsp = dsp + 1
        elif op == 3:
            t: int = dstack[dsp - 1]
            dstack[dsp - 1] = dstack[dsp - 2]
            dstack[dsp - 2] = t
        elif op == 4:
            dstack[dsp] = dstack[dsp - 2]
            dsp = dsp + 1
        elif op == 5:
            dsp = dsp - 1
            dstack[dsp - 1] = dstack[dsp - 1] + dstack[dsp]
        elif op == 6:
            dsp = dsp - 1
            dstack[dsp - 1] = dstack[dsp - 1] - dstack[dsp]
        elif op == 7:
            dsp = dsp - 1
            dstack[dsp - 1] = dstack[dsp - 1] * dstack[dsp]
        elif op == 8:
            dsp = dsp - 1
            dstack[dsp - 1] = dstack[dsp - 1] % dstack[dsp]
        elif op == 9:
            wid: int = prog[pc]
            pc = pc + 1
            rstack[rsp] = pc
            rsp = rsp + 1
            pc = words[wid]
        elif op == 10:
            rsp = rsp - 1
            pc = rstack[rsp]
        elif op == 11:
            break
    return dstack[dsp - 1]


def benchmark() -> int:
    # Colon words:
    # word 0 (SQUARE @ 0): DUP MUL RET
    # word 1 (POLY @ 3): DUP CALL(0) SWAP LIT 3 MUL ADD LIT 7 ADD LIT 4093 MOD RET
    # word 2 (MIX @ 16): OVER CALL(1) SWAP CALL(1) ADD LIT 4093 MOD RET
    # main @ 26: LIT x LIT y CALL(2) CALL(1) HALT
    prog: list[int] = [
        2, 7, 10,                                       # 0..2: SQUARE
        2, 9, 0, 3, 1, 3, 7, 5, 1, 7, 5, 1, 4093, 8, 10,  # 3..17: POLY
        4, 9, 1, 3, 9, 1, 5, 1, 4093, 8, 10,            # 18..28: MIX
        1, 0, 1, 0, 9, 2, 9, 1, 11,                     # 29..37: MAIN (lit slots at 30, 32)
    ]
    words: list[int] = [0, 3, 18]
    dstack: list[int] = [0] * 32
    rstack: list[int] = [0] * 16

    seed: int = 30917
    checksum: int = 0
    i: int = 0
    while i < 256:
        seed = (seed * 1319 + 17471) & 0x7FFF
        prog[30] = seed & 255
        seed = (seed * 1319 + 17471) & 0x7FFF
        prog[32] = seed & 255
        val: int = run_forth(prog, 29, dstack, rstack, words)
        checksum = (checksum * 31 + val) % 16777213
        i = i + 1
    return checksum
