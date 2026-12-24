OP: list[int] = [0] * 64
A1: list[int] = [0] * 64
A2: list[int] = [0] * 64
LAT: list[int] = [0] * 64
VAL: list[int] = [0] * 64
LIVE: list[int] = [0] * 64


def benchmark() -> int:
    # SSA opcodes: 0=CONST, 1=ADD, 2=SUB, 3=MUL, 4=XOR, 5=BR_Z(cond,t,f), 6=PARAM
    # Lattice states: 0=TOP, 1=CONST, 2=OVERDEFINED
    n: int = 64
    op: list[int] = OP
    a1: list[int] = A1
    a2: list[int] = A2
    lat: list[int] = LAT
    val: list[int] = VAL
    live: list[int] = LIVE
    checksum: int = 0
    fn_id: int = 0
    while fn_id < 60:
        seed: int = 2311 + fn_id * 3571
        i: int = 0
        while i < n:
            live[i] = 1
            lat[i] = 0
            val[i] = 0
            if i < 6:
                op[i] = 0
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                a1[i] = (seed >> 8) & 63
                a2[i] = 0
            elif i < 10:
                op[i] = 6
                a1[i] = i
                a2[i] = 0
            else:
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                code: int = 1 + ((seed >> 8) % 5)
                op[i] = code
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                a1[i] = (seed >> 8) % i
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                a2[i] = (seed >> 8) % i
            i = i + 1
        pass_num: int = 0
        folded: int = 0
        dead_br: int = 0
        while pass_num < 4:
            i = 0
            while i < n:
                if live[i] == 1:
                    c: int = op[i]
                    if c == 0:
                        lat[i] = 1
                        val[i] = a1[i]
                    elif c == 6:
                        lat[i] = 2
                    elif c == 5:
                        if lat[a1[i]] == 1:
                            dead_br = dead_br + 1
                            if val[a1[i]] == 0 and i + 1 < n:
                                live[i + 1] = 0
                            lat[i] = 1
                            val[i] = val[a2[i]]
                        elif lat[a1[i]] == 2:
                            lat[i] = 2
                    else:
                        l1: int = lat[a1[i]]
                        l2: int = lat[a2[i]]
                        if l1 == 1 and l2 == 1:
                            v1: int = val[a1[i]]
                            v2: int = val[a2[i]]
                            res: int = 0
                            if c == 1:
                                res = (v1 + v2) & 0xFFFF
                            elif c == 2:
                                res = (v1 - v2) & 0xFFFF
                            elif c == 3:
                                res = (v1 * v2) & 0xFFFF
                            else:
                                res = (v1 ^ v2) & 0xFFFF
                            lat[i] = 1
                            val[i] = res
                            folded = folded + 1
                        elif l1 == 2 or l2 == 2:
                            lat[i] = 2
                i = i + 1
            pass_num = pass_num + 1
        i = 0
        while i < n:
            if live[i] == 1 and lat[i] == 1:
                checksum = (checksum * 19 + val[i] + i) % 16777213
            i = i + 1
        checksum = (checksum + folded * 7 + dead_br * 13) % 16777213
        fn_id = fn_id + 1
    return checksum & 0x7FFFFFFF
