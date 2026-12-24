def benchmark() -> int:
    # 8-symbol rANS coder with scale M = 64 (6 bits), byte renormalization L = 4096
    freq: list[int] = [20, 14, 10, 7, 5, 4, 2, 2]
    cum: list[int] = [0, 20, 34, 44, 51, 56, 60, 62]
    sym_lut: list[int] = [0] * 64
    s: int = 0
    while s < 8:
        j: int = 0
        while j < freq[s]:
            sym_lut[cum[s] + j] = s
            j = j + 1
        s = s + 1
    n: int = 96
    syms: list[int] = [0] * n
    stream: list[int] = [0] * 192
    checksum: int = 0
    blk: int = 0
    while blk < 64:
        seed: int = 5501 + blk * 7907
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            syms[i] = sym_lut[(seed >> 4) & 63]
            i = i + 1
        # Encode backwards
        state: int = 4096
        sp: int = 0
        i = n - 1
        while i >= 0:
            sym: int = syms[i]
            f: int = freq[sym]
            c: int = cum[sym]
            x_max: int = (4096 >> 6) * 256 * f
            while state >= x_max:
                stream[sp] = state & 255
                sp = sp + 1
                state = state >> 8
            state = ((state // f) << 6) + (state % f) + c
            i = i - 1
        final_state: int = state
        # Decode forwards and verify exact match
        mismatch: int = 0
        i = 0
        while i < n:
            slot: int = state & 63
            sym = sym_lut[slot]
            if sym != syms[i]:
                mismatch = mismatch + 1
            state = freq[sym] * (state >> 6) + slot - cum[sym]
            while state < 4096 and sp > 0:
                sp = sp - 1
                state = (state << 8) | stream[sp]
            i = i + 1
        checksum = (checksum * 31 + (final_state & 0xFFFF) + mismatch * 1009 + state) % 16777213
        blk = blk + 1
    return checksum & 0x7FFFFFFF
