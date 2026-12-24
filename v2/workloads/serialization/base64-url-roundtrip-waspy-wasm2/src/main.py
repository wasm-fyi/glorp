def init_tables(enc_tbl: list[int], dec_tbl: list[int]) -> None:
    i: int = 0
    while i < 128:
        dec_tbl[i] = 0
        i = i + 1
    i = 0
    while i < 26:
        enc_tbl[i] = 65 + i
        dec_tbl[65 + i] = i
        enc_tbl[26 + i] = 97 + i
        dec_tbl[97 + i] = 26 + i
        i = i + 1
    i = 0
    while i < 10:
        enc_tbl[52 + i] = 48 + i
        dec_tbl[48 + i] = 52 + i
        i = i + 1
    enc_tbl[62] = 45
    dec_tbl[45] = 62
    enc_tbl[63] = 95
    dec_tbl[95] = 63


ENC_TBL: list[int] = [0] * 64
DEC_TBL: list[int] = [0] * 128
RAW: list[int] = [0] * 96
B64: list[int] = [0] * 128
OUT: list[int] = [0] * 96


def benchmark() -> int:
    enc_tbl: list[int] = ENC_TBL
    dec_tbl: list[int] = DEC_TBL
    init_tables(enc_tbl, dec_tbl)

    raw: list[int] = RAW
    b64: list[int] = B64
    out: list[int] = OUT

    seed: int = 19283
    checksum: int = 0
    frame: int = 0
    while frame < 96:
        n: int = 48 + (frame % 48)
        i: int = 0
        while i < n:
            seed = (seed * 1367 + 28657) & 0x7FFF
            raw[i] = seed & 255
            i = i + 1

        # Encode to URL-safe Base64
        epos: int = 0
        i = 0
        while i + 2 < n:
            v: int = (raw[i] << 16) | (raw[i + 1] << 8) | raw[i + 2]
            b64[epos] = enc_tbl[(v >> 18) & 63]
            b64[epos + 1] = enc_tbl[(v >> 12) & 63]
            b64[epos + 2] = enc_tbl[(v >> 6) & 63]
            b64[epos + 3] = enc_tbl[v & 63]
            epos = epos + 4
            i = i + 3
        rem: int = n - i
        if rem == 1:
            v1: int = raw[i] << 16
            b64[epos] = enc_tbl[(v1 >> 18) & 63]
            b64[epos + 1] = enc_tbl[(v1 >> 12) & 63]
            epos = epos + 2
        elif rem == 2:
            v2: int = (raw[i] << 16) | (raw[i + 1] << 8)
            b64[epos] = enc_tbl[(v2 >> 18) & 63]
            b64[epos + 1] = enc_tbl[(v2 >> 12) & 63]
            b64[epos + 2] = enc_tbl[(v2 >> 6) & 63]
            epos = epos + 3

        # Decode back
        dpos: int = 0
        j: int = 0
        while j + 3 < epos:
            u: int = (dec_tbl[b64[j]] << 18) | (dec_tbl[b64[j + 1]] << 12) | (dec_tbl[b64[j + 2]] << 6) | dec_tbl[b64[j + 3]]
            out[dpos] = (u >> 16) & 255
            out[dpos + 1] = (u >> 8) & 255
            out[dpos + 2] = u & 255
            dpos = dpos + 3
            j = j + 4
        r2: int = epos - j
        if r2 == 2:
            u2: int = (dec_tbl[b64[j]] << 18) | (dec_tbl[b64[j + 1]] << 12)
            out[dpos] = (u2 >> 16) & 255
            dpos = dpos + 1
        elif r2 == 3:
            u3: int = (dec_tbl[b64[j]] << 18) | (dec_tbl[b64[j + 1]] << 12) | (dec_tbl[b64[j + 2]] << 6)
            out[dpos] = (u3 >> 16) & 255
            out[dpos + 1] = (u3 >> 8) & 255
            dpos = dpos + 2

        ok: int = 1 if dpos == n else 0
        k: int = 0
        while k < n:
            if out[k] != raw[k]:
                ok = 0
            checksum = (checksum * 31 + out[k] + b64[k]) % 16777213
            k = k + 1
        checksum = (checksum + ok * 7) % 16777213
        frame = frame + 1

    return checksum
