def benchmark() -> int:
    n: int = 16
    dist: list[int] = [0] * (n * n)
    active: list[int] = [0] * n
    size: list[int] = [0] * n
    checksum: int = 0
    trial: int = 0
    while trial < 32:
        seed: int = 31337 + trial * 65537
        i: int = 0
        while i < n:
            active[i] = 1
            size[i] = 1
            dist[i * n + i] = 0
            j: int = i + 1
            while j < n:
                seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
                d: int = 100 + ((seed >> 6) & 4095)
                dist[i * n + j] = d
                dist[j * n + i] = d
                j = j + 1
            i = i + 1
        step: int = 0
        while step < n - 1:
            best_d: int = 1000000000
            bi: int = 0
            bj: int = 1
            i = 0
            while i < n:
                if active[i] == 1:
                    j = i + 1
                    while j < n:
                        if active[j] == 1:
                            d = dist[i * n + j]
                            if d < best_d:
                                best_d = d
                                bi = i
                                bj = j
                        j = j + 1
                i = i + 1
            checksum = (checksum * 29 + best_d + bi * 17 + bj) % 16777213
            si: int = size[bi]
            sj: int = size[bj]
            tot: int = si + sj
            k: int = 0
            while k < n:
                if active[k] == 1 and k != bi and k != bj:
                    nd: int = (dist[bi * n + k] * si + dist[bj * n + k] * sj) // tot
                    dist[bi * n + k] = nd
                    dist[k * n + bi] = nd
                k = k + 1
            size[bi] = tot
            active[bj] = 0
            step = step + 1
        trial = trial + 1
    return checksum & 0x7FFFFFFF
