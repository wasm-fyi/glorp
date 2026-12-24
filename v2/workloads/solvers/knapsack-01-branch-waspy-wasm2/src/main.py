def benchmark() -> int:
    cap: int = 160
    n_items: int = 40
    dp: list[int] = [0] * (cap + 1)
    wt: list[int] = [0] * n_items
    val: list[int] = [0] * n_items

    seed: int = 49157
    checksum: int = 0
    inst: int = 0
    while inst < 24:
        i: int = 0
        while i < n_items:
            seed = (seed * 1307 + 21523) & 0x7FFF
            wt[i] = 2 + (seed % 29)
            seed = (seed * 1307 + 21523) & 0x7FFF
            val[i] = 5 + (seed % 97)
            i = i + 1

        c: int = 0
        while c <= cap:
            dp[c] = 0
            c = c + 1

        i = 0
        while i < n_items:
            w: int = wt[i]
            v: int = val[i]
            c = cap
            while c >= w:
                cand: int = dp[c - w] + v
                if cand > dp[c]:
                    dp[c] = cand
                c = c - 1
            i = i + 1

        checksum = (checksum * 37 + dp[cap] + dp[cap >> 1]) % 16777213
        inst = inst + 1

    return checksum
