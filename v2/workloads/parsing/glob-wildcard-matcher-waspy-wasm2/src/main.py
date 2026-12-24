def glob_match(text: list[int], tlen: int, pat: list[int], plen: int) -> int:
    ti: int = 0
    pi: int = 0
    star_p: int = -1
    star_t: int = 0
    while ti < tlen:
        if pi < plen and (pat[pi] == 63 or pat[pi] == text[ti]):
            ti += 1
            pi += 1
        elif pi < plen and pat[pi] == 42:
            star_p = pi
            star_t = ti
            pi += 1
        elif star_p != -1:
            pi = star_p + 1
            star_t += 1
            ti = star_t
        else:
            return 0
    while pi < plen and pat[pi] == 42:
        pi += 1
    if pi == plen:
        return 1
    return 0

def benchmark() -> int:
    # 64 synthetic paths and 16 wildcard patterns (42='*', 63='?', 47='/')
    text: list[int] = [0] * 24
    pat: list[int] = [0] * 12
    seed: int = 4247
    matches: int = 0
    digest: int = 0
    p_idx: int = 0
    while p_idx < 64:
        # Build path like "a/b0c/d1e/f2"
        tlen: int = 12 + (p_idx & 7)
        k: int = 0
        while k < tlen:
            if k == 3 or k == 8:
                text[k] = 47
            else:
                seed = (seed * 25173 + 13849) & 0xFFFF
                text[k] = 97 + (seed & 3)
            k += 1
        q_idx: int = 0
        while q_idx < 16:
            plen: int = 6 + (q_idx & 3)
            k = 0
            while k < plen:
                r: int = (q_idx * 7 + k * 5) & 7
                if r == 0 or r == 4:
                    pat[k] = 42  # '*'
                elif r == 1:
                    pat[k] = 63  # '?'
                elif r == 2:
                    pat[k] = 47  # '/'
                else:
                    pat[k] = 97 + (r & 3)
                k += 1
            m: int = glob_match(text, tlen, pat, plen)
            matches += m
            digest = (digest * 7 + m * (p_idx + q_idx + 1)) % 16777213
            q_idx += 1
        p_idx += 1
    return (digest + matches * 131) % 16777213
