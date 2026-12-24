def cmp_ver(a_maj: int, a_min: int, a_pat: int, b_maj: int, b_min: int, b_pat: int) -> int:
    if a_maj != b_maj:
        if a_maj < b_maj:
            return -1
        return 1
    if a_min != b_min:
        if a_min < b_min:
            return -1
        return 1
    if a_pat != b_pat:
        if a_pat < b_pat:
            return -1
        return 1
    return 0

def satisfies_rule(maj: int, mn: int, pat: int, op: int, rmaj: int, rmin: int, rpat: int) -> int:
    c: int = cmp_ver(maj, mn, pat, rmaj, rmin, rpat)
    if op == 0:  # >=
        if c >= 0:
            return 1
        return 0
    if op == 1:  # <
        if c < 0:
            return 1
        return 0
    if op == 2:  # ^ (caret)
        if c < 0:
            return 0
        if rmaj > 0:
            if maj == rmaj:
                return 1
            return 0
        if rmin > 0:
            if maj == 0 and mn == rmin:
                return 1
            return 0
        if maj == 0 and mn == 0 and pat == rpat:
            return 1
        return 0
    # op == 3: ~ (tilde)
    if c >= 0 and maj == rmaj and mn == rmin:
        return 1
    return 0

P_MAJ: list[int] = [0] * 128
P_MIN: list[int] = [0] * 128
P_PAT: list[int] = [0] * 128

def benchmark() -> int:
    n_pkgs: int = 128
    p_maj: list[int] = P_MAJ
    p_min: list[int] = P_MIN
    p_pat: list[int] = P_PAT
    seed: int = 2026
    i: int = 0
    while i < n_pkgs:
        seed = (seed * 25173 + 13849) & 0xFFFF
        p_maj[i] = seed & 3
        p_min[i] = (seed >> 2) & 7
        p_pat[i] = (seed >> 5) & 15
        i += 1
    checksum: int = 0
    q: int = 0
    while q < 24:
        seed = (seed * 25173 + 13849) & 0xFFFF
        op: int = q & 3
        rmaj: int = seed & 3
        rmin: int = (seed >> 2) & 7
        rpat: int = (seed >> 5) & 7
        best_idx: int = -1
        matched: int = 0
        i = 0
        while i < n_pkgs:
            if satisfies_rule(p_maj[i], p_min[i], p_pat[i], op, rmaj, rmin, rpat) == 1:
                matched += 1
                if best_idx == -1:
                    best_idx = i
                elif cmp_ver(p_maj[i], p_min[i], p_pat[i], p_maj[best_idx], p_min[best_idx], p_pat[best_idx]) > 0:
                    best_idx = i
            i += 1
        checksum = (checksum * 23 + matched * 17 + (best_idx + 1)) % 16777213
        q += 1
    return checksum
