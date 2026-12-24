def read_byte(mem: list[int], addr: int) -> int:
    a: int = addr & 4095
    word_idx: int = (a // 3) % 512
    shift: int = (a % 3) * 8
    return (mem[word_idx] >> shift) & 255


def write_byte(mem: list[int], addr: int, val: int) -> int:
    a: int = addr & 4095
    word_idx: int = (a // 3) % 512
    shift: int = (a % 3) * 8
    mask: int = 255 << shift
    cur: int = mem[word_idx]
    mem[word_idx] = (cur & (~mask)) | ((val & 255) << shift)
    return 0


def write_op(mem: list[int], addr: int, op: int) -> int:
    write_byte(mem, addr, (op >> 8) & 255)
    write_byte(mem, addr + 1, op & 255)
    return 0


MEM: list[int] = [0] * 512
V: list[int] = [0] * 16
STACK: list[int] = [0] * 16
FB: list[int] = [0] * 128


def benchmark() -> int:
    # 4 KiB address space mapped onto 512 packed 24-bit words + 64x32 display (128 16-bit ints)
    mem: list[int] = MEM
    v: list[int] = V
    stack: list[int] = STACK
    fb: list[int] = FB
    z: int = 0
    while z < 512:
        mem[z] = 0
        z = z + 1
    z = 0
    while z < 16:
        v[z] = 0
        stack[z] = 0
        z = z + 1
    z = 0
    while z < 128:
        fb[z] = 0
        z = z + 1

    # Load 8-byte sprite at 0x300
    i: int = 0
    while i < 8:
        write_byte(mem, 768 + i, (170 ^ (i * 29 + 15)) & 255)
        i = i + 1

    # Load synthetic CHIP-8 program at 0x200 (512):
    # 0x200: 6005 (LD V0, 5)
    # 0x202: 6103 (LD V1, 3)
    # 0x204: 6220 (LD V2, 32)  loop counter
    # 0x206: A300 (LD I, 0x300)
    # 0x208: D014 (DRW V0, V1, 4)
    # 0x20A: 7003 (ADD V0, 3)
    # 0x20C: 7102 (ADD V1, 2)
    # 0x20E: 8302 (AND V3, V0)
    # 0x210: 8313 (XOR V3, V1)
    # 0x212: 8304 (ADD V3, V0)
    # 0x214: 72FF (ADD V2, 255 -> V2 -= 1)
    # 0x216: 3200 (SE V2, 0 -> skip jump when done)
    # 0x218: 1208 (JP 0x208)
    # 0x21A: 0000 (HALT)
    write_op(mem, 512, 24581)
    write_op(mem, 514, 24835)
    write_op(mem, 516, 25120)
    write_op(mem, 518, 41728)
    write_op(mem, 520, 53268)
    write_op(mem, 522, 28675)
    write_op(mem, 524, 28930)
    write_op(mem, 526, 33538)
    write_op(mem, 528, 33555)
    write_op(mem, 530, 33540)
    write_op(mem, 532, 29439)
    write_op(mem, 534, 12800)
    write_op(mem, 536, 4616)
    write_op(mem, 538, 0)

    pc: int = 512
    reg_i: int = 0
    sp: int = 0
    cycles: int = 0
    collisions: int = 0
    while cycles < 600:
        hi: int = read_byte(mem, pc)
        lo: int = read_byte(mem, pc + 1)
        op: int = (hi << 8) | lo
        pc = (pc + 2) & 4095
        if op == 0:
            break
        nibble: int = (op >> 12) & 15
        x: int = (op >> 8) & 15
        y: int = (op >> 4) & 15
        nn: int = op & 255
        nnn: int = op & 4095
        if nibble == 1:
            pc = nnn
        elif nibble == 2:
            stack[sp & 15] = pc
            sp = sp + 1
            pc = nnn
        elif nibble == 3:
            if v[x] == nn:
                pc = (pc + 2) & 4095
        elif nibble == 6:
            v[x] = nn
        elif nibble == 7:
            v[x] = (v[x] + nn) & 255
        elif nibble == 8:
            sub: int = op & 15
            if sub == 2:
                v[x] = v[x] & v[y]
            elif sub == 3:
                v[x] = v[x] ^ v[y]
            elif sub == 4:
                s: int = v[x] + v[y]
                v[15] = 1 if s > 255 else 0
                v[x] = s & 255
        elif nibble == 10:
            reg_i = nnn
        elif nibble == 13:
            rows: int = op & 15
            vx: int = v[x] & 63
            vy: int = v[y] & 31
            v[15] = 0
            r: int = 0
            while r < rows:
                sbyte: int = read_byte(mem, reg_i + r)
                py: int = (vy + r) & 31
                b: int = 0
                while b < 8:
                    if ((sbyte >> (7 - b)) & 1) != 0:
                        px: int = (vx + b) & 63
                        word: int = py * 4 + (px >> 4)
                        bit: int = 1 << (px & 15)
                        if (fb[word] & bit) != 0:
                            v[15] = 1
                            collisions = collisions + 1
                        fb[word] = fb[word] ^ bit
                    b = b + 1
                r = r + 1
        cycles = cycles + 1

    checksum: int = (cycles * 19 + collisions * 73) % 16777213
    k: int = 0
    while k < 16:
        checksum = (checksum * 31 + v[k]) % 16777213
        k = k + 1
    k = 0
    while k < 128:
        checksum = (checksum + (fb[k] & 65535)) % 16777213
        k = k + 1
    return checksum
