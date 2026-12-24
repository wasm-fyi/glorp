MTF: list[int] = [0] * 32
INP: list[int] = [0] * 128
OUT: list[int] = [0] * 256


def benchmark() -> int:
    # Move-to-front (alphabet 32) + bijective RLE0 (RUNA=0, RUNB=1, sym+1)
    alpha: int = 32
    n: int = 128
    mtf: list[int] = MTF
    inp: list[int] = INP
    out: list[int] = OUT
    checksum: int = 0
    block: int = 0
    while block < 60:
        seed: int = 1999 + block * 4211
        i: int = 0
        while i < alpha:
            mtf[i] = i
            i = i + 1
        # Skewed byte stream with repeated local symbols
        cur: int = block & 31
        i = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            r: int = (seed >> 8) & 15
            if r < 9:
                inp[i] = cur
            elif r < 13:
                cur = (cur + 1 + (r & 1)) & 31
                inp[i] = cur
            else:
                cur = (seed >> 10) & 31
                inp[i] = cur
            i = i + 1
        out_len: int = 0
        zrun: int = 0
        i = 0
        while i < n:
            sym: int = inp[i]
            pos: int = 0
            while mtf[pos] != sym:
                pos = pos + 1
            j: int = pos
            while j > 0:
                mtf[j] = mtf[j - 1]
                j = j - 1
            mtf[0] = sym
            if pos == 0:
                zrun = zrun + 1
            else:
                while zrun > 0:
                    zrun = zrun - 1
                    out[out_len] = zrun & 1
                    out_len = out_len + 1
                    zrun = zrun >> 1
                out[out_len] = pos + 1
                out_len = out_len + 1
            i = i + 1
        while zrun > 0:
            zrun = zrun - 1
            out[out_len] = zrun & 1
            out_len = out_len + 1
            zrun = zrun >> 1
        i = 0
        while i < out_len:
            checksum = (checksum * 19 + out[i] + 1) % 16777213
            i = i + 1
        checksum = (checksum * 31 + out_len) % 16777213
        block = block + 1
    return checksum & 0x7FFFFFFF
