def dispatch_state(st: int, acc: int, token: int) -> int:
    if st == 0:
        return (acc + token * 3 + 7) & 0xFFFF
    if st == 1:
        return (acc ^ (token * 11)) & 0xFFFF
    if st == 2:
        return ((acc << 1) + token) & 0xFFFF
    if st == 3:
        return ((acc >> 1) + token * 5) & 0xFFFF
    if st == 4:
        return (acc + (token ^ 0x5A)) & 0xFFFF
    if st == 5:
        return (acc * 3 + token) & 0xFFFF
    if st == 6:
        return (acc - token + 4096) & 0xFFFF
    if st == 7:
        return ((acc ^ 0xA55A) + token) & 0xFFFF
    if st == 8:
        return (acc + ((token & 15) * 13)) & 0xFFFF
    if st == 9:
        return ((acc * 5) ^ token) & 0xFFFF
    if st == 10:
        return (acc + (token >> 1) + 19) & 0xFFFF
    if st == 11:
        return ((acc + token) ^ (acc >> 3)) & 0xFFFF
    if st == 12:
        return (acc + token * 7 + 1) & 0xFFFF
    if st == 13:
        return ((acc ^ token) * 3) & 0xFFFF
    if st == 14:
        return (acc + (token & 31) + 29) & 0xFFFF
    return ((acc >> 2) ^ (token * 17)) & 0xFFFF


def benchmark() -> int:
    # 16-state x 4-input dense transition table
    trans: list[int] = [0] * 64
    hits: list[int] = [0] * 16
    s: int = 0
    while s < 16:
        k: int = 0
        while k < 4:
            trans[s * 4 + k] = (s * 5 + k * 3 + 1) & 15
            k = k + 1
        s = s + 1

    state: int = 0
    acc: int = 1234
    seed: int = 39103
    step: int = 0
    while step < 4096:
        seed = (seed * 1543 + 19889) & 0x7FFF
        tok: int = seed & 255
        inp: int = (tok ^ (acc & 3)) & 3
        acc = dispatch_state(state, acc, tok)
        hits[state] = hits[state] + 1
        state = trans[state * 4 + inp]
        step = step + 1

    checksum: int = acc
    s = 0
    while s < 16:
        checksum = (checksum * 31 + hits[s]) % 16777213
        s = s + 1
    return checksum
