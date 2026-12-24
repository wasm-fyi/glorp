EU: list[int] = [0] * 120
EV: list[int] = [0] * 120
EW: list[int] = [0] * 120
DIST: list[int] = [0] * 40


def benchmark() -> int:
    # 40-node directed graph with 120 signed edges
    n: int = 40
    m: int = 120
    eu: list[int] = EU
    ev: list[int] = EV
    ew: list[int] = EW
    dist: list[int] = DIST
    inf: int = 100000000

    rng: int = 246813
    checksum: int = 0
    neg_cycles: int = 0

    trial: int = 0
    while trial < 4:
        e: int = 0
        while e < m:
            rng = (rng * 1597 + 51749) & 1048575
            if e < n - 1:
                u: int = e
                v: int = e + 1
                w: int = 5 + ((rng >> 6) & 31)
            else:
                u = (rng >> 6) % n
                v = (rng >> 12) % n
                if u == v:
                    v = (v + 1) % n
                # Mostly positive weights, plus a few negative forward/cross weights
                if u < v:
                    w = ((rng >> 4) % 45) - 10
                else:
                    w = 20 + ((rng >> 4) % 40)
            eu[e] = u
            ev[e] = v
            ew[e] = w
            e = e + 1

        # Inject a negative cycle on trial 2 to exercise negative-cycle detection
        if trial == 2:
            eu[m - 3] = 5
            ev[m - 3] = 6
            ew[m - 3] = -15
            eu[m - 2] = 6
            ev[m - 2] = 7
            ew[m - 2] = -15
            eu[m - 1] = 7
            ev[m - 1] = 5
            ew[m - 1] = -15

        i: int = 0
        while i < n:
            dist[i] = inf
            i = i + 1
        dist[0] = 0

        # V - 1 relaxation passes with early termination
        it: int = 0
        while it < n - 1:
            changed: int = 0
            e = 0
            while e < m:
                du: int = dist[eu[e]]
                if du < inf:
                    nd: int = du + ew[e]
                    if nd < dist[ev[e]]:
                        dist[ev[e]] = nd
                        changed = 1
                e = e + 1
            if changed == 0:
                break
            it = it + 1

        # V-th pass negative cycle check
        has_neg: int = 0
        e = 0
        while e < m:
            du2: int = dist[eu[e]]
            if du2 < inf and du2 + ew[e] < dist[ev[e]]:
                has_neg = 1
                break
            e = e + 1
        if has_neg == 1:
            neg_cycles = neg_cycles + 1

        i = 0
        while i < n:
            d_val: int = dist[i]
            if d_val == inf:
                d_val = 9999
            elif d_val < 0:
                d_val = -d_val + 1000
            checksum = (checksum * 17 + (d_val & 65535)) % 16777213
            i = i + 1
        trial = trial + 1

    return (checksum + neg_cycles * 1009) % 16777213
