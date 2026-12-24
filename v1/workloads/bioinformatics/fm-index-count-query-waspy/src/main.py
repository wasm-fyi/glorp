def cmp_rot(text: list[int], n: int, a: int, b: int) -> int:
    k: int = 0
    while k < n:
        ca: int = text[(a + k) % n]
        cb: int = text[(b + k) % n]
        if ca != cb:
            return ca - cb
        k = k + 1
    return 0


TEXT: list[int] = [0] * 64
SA: list[int] = [0] * 64
BWT: list[int] = [0] * 64
C_TBL: list[int] = [0] * 6
OCC: list[int] = [0] * 325
PAT: list[int] = [0] * 4


def benchmark() -> int:
    # Alphabet: 0=sentinel $, 1=A, 2=C, 3=G, 4=T
    n: int = 64
    text: list[int] = TEXT
    sa: list[int] = SA
    bwt: list[int] = BWT
    c_tbl: list[int] = C_TBL
    occ: list[int] = OCC
    pat: list[int] = PAT
    checksum: int = 0
    batch: int = 0
    while batch < 12:
        seed: int = 9187 + batch * 1237
        i: int = 0
        while i < n - 1:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            text[i] = 1 + ((seed >> 8) & 3)
            sa[i] = i
            i = i + 1
        text[n - 1] = 0
        sa[n - 1] = n - 1
        # Insertion sort suffix rotations
        i = 1
        while i < n:
            key: int = sa[i]
            j: int = i - 1
            while j >= 0 and cmp_rot(text, n, sa[j], key) > 0:
                sa[j + 1] = sa[j]
                j = j - 1
            sa[j + 1] = key
            i = i + 1
        i = 0
        while i < 6:
            c_tbl[i] = 0
            i = i + 1
        i = 0
        while i < n:
            ch: int = text[(sa[i] + n - 1) % n]
            bwt[i] = ch
            c_tbl[ch + 1] = c_tbl[ch + 1] + 1
            i = i + 1
        i = 1
        while i < 6:
            c_tbl[i] = c_tbl[i] + c_tbl[i - 1]
            i = i + 1
        c: int = 0
        while c < 5:
            occ[c * (n + 1)] = 0
            i = 0
            while i < n:
                add: int = 0
                if bwt[i] == c:
                    add = 1
                occ[c * (n + 1) + i + 1] = occ[c * (n + 1) + i] + add
                i = i + 1
            c = c + 1
        # Backward search queries
        q: int = 0
        while q < 32:
            p: int = 0
            while p < 3:
                pat[p] = 1 + (((q * 7 + p * 3 + batch) >> 1) & 3)
                p = p + 1
            lo: int = 0
            hi: int = n
            p = 2
            while p >= 0 and lo < hi:
                ch = pat[p]
                lo = c_tbl[ch] + occ[ch * (n + 1) + lo]
                hi = c_tbl[ch] + occ[ch * (n + 1) + hi]
                p = p - 1
            checksum = (checksum * 23 + (hi - lo) + 1) % 16777213
            q = q + 1
        batch = batch + 1
    return checksum & 0x7FFFFFFF
