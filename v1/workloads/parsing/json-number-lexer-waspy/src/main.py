def write_int(buf: list[int], pos: int, v: int) -> int:
    if v < 0:
        buf[pos] = 45  # minus
        pos += 1
        v = -v
    d2: int = (v // 100) % 10
    d1: int = (v // 10) % 10
    d0: int = v % 10
    if d2 > 0:
        buf[pos] = 48 + d2
        pos += 1
    if d2 > 0 or d1 > 0:
        buf[pos] = 48 + d1
        pos += 1
    buf[pos] = 48 + d0
    return pos + 1

def benchmark() -> int:
    # Reuse a 256-byte JSON chunk buffer across 12 nested JSON payloads
    buf: list[int] = [0] * 256
    stack: list[int] = [0] * 32
    max_depth: int = 0
    num_count: int = 0
    valid: int = 1
    acc: int = 0
    doc: int = 0
    while doc < 12:
        pos: int = 0
        buf[pos] = 91  # '['
        pos += 1
        grp: int = 0
        while grp < 4:
            if grp > 0:
                buf[pos] = 44  # ','
                pos += 1
            buf[pos] = 123  # '{'
            buf[pos + 1] = 91  # '['
            pos += 2
            k: int = 0
            while k < 4:
                if k > 0:
                    buf[pos] = 44
                    pos += 1
                val: int = ((doc * 23 + grp * 19 + k * 37) % 500) - 250
                pos = write_int(buf, pos, val)
                k += 1
            buf[pos] = 93  # ']'
            buf[pos + 1] = 125  # '}'
            pos += 2
            grp += 1
        buf[pos] = 93
        pos += 1
        sp: int = 0
        i: int = 0
        while i < pos:
            ch: int = buf[i]
            if ch == 32 or ch == 10 or ch == 44 or ch == 58:
                i += 1
            elif ch == 91 or ch == 123:
                stack[sp] = ch
                sp += 1
                if sp > max_depth:
                    max_depth = sp
                i += 1
            elif ch == 93 or ch == 125:
                if sp <= 0:
                    valid = 0
                else:
                    sp -= 1
                    opener: int = stack[sp]
                    if (ch == 93 and opener != 91) or (ch == 125 and opener != 123):
                        valid = 0
                i += 1
            elif ch == 45 or (ch >= 48 and ch <= 57):
                sign: int = 1
                if ch == 45:
                    sign = -1
                    i += 1
                num: int = 0
                while i < pos and buf[i] >= 48 and buf[i] <= 57:
                    num = num * 10 + (buf[i] - 48)
                    i += 1
                signed_v: int = sign * num
                num_count += 1
                acc = (acc * 13 + signed_v + 512) % 16777213
            else:
                valid = 0
                i += 1
        if sp != 0:
            valid = 0
        doc += 1
    return (acc + num_count * 73 + max_depth * 19 + valid * 1009) % 16777213
