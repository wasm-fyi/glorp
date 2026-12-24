def precompute_brackets(code: list[int], clen: int, jump: list[int], bstack: list[int]) -> None:
    sp: int = 0
    i: int = 0
    while i < clen:
        c: int = code[i]
        if c == 91:  # '['
            bstack[sp] = i
            sp = sp + 1
        elif c == 93:  # ']'
            sp = sp - 1
            open_pos: int = bstack[sp]
            jump[open_pos] = i
            jump[i] = open_pos
        i = i + 1


def run_bf(code: list[int], clen: int, jump: list[int], tape: list[int]) -> int:
    pc: int = 0
    dp: int = 0
    steps: int = 0
    while pc < clen:
        op: int = code[pc]
        if op == 62:  # '>'
            dp = (dp + 1) & 63
        elif op == 60:  # '<'
            dp = (dp - 1) & 63
        elif op == 43:  # '+'
            tape[dp] = (tape[dp] + 1) & 255
        elif op == 45:  # '-'
            tape[dp] = (tape[dp] - 1) & 255
        elif op == 91:  # '['
            if tape[dp] == 0:
                pc = jump[pc]
        elif op == 93:  # ']'
            if tape[dp] != 0:
                pc = jump[pc]
        pc = pc + 1
        steps = steps + 1
    return steps


def benchmark() -> int:
    # Brainfuck program: multiplies tape[0] * tape[1] into tape[2], then copies tape[2] to tape[3] and tape[4]
    # [->[->+>+<<]>>[-<<+>>]<<<]>>[->+>+<<]
    code: list[int] = [
        91, 45, 62, 91, 45, 62, 43, 62, 43, 60, 60, 93,
        62, 62, 91, 45, 60, 60, 43, 62, 62, 93, 60, 60, 60, 93,
        62, 62, 91, 45, 62, 43, 62, 43, 60, 60, 93,
    ]
    clen: int = 37
    jump: list[int] = [0] * clen
    bstack: list[int] = [0] * 16
    tape: list[int] = [0] * 64
    precompute_brackets(code, clen, jump, bstack)

    checksum: int = 0
    a: int = 2
    while a <= 14:
        b: int = 2
        while b <= 14:
            i: int = 0
            while i < 8:
                tape[i] = 0
                i = i + 1
            tape[0] = a
            tape[1] = b
            steps: int = run_bf(code, clen, jump, tape)
            checksum = (checksum * 31 + tape[3] + tape[4] + (steps & 255)) % 16777213
            b = b + 1
        a = a + 1

    return checksum
