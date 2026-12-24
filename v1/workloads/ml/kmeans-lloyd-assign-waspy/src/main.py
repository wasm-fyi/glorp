PTS: list[int] = [0] * 384
CENTS: list[int] = [0] * 24
ASSIGN: list[int] = [0] * 96
SUMS: list[int] = [0] * 24
CNTS: list[int] = [0] * 6


def benchmark() -> int:
    n_pts: int = 96
    k_clusters: int = 6
    dim: int = 4
    pts: list[int] = PTS
    cents: list[int] = CENTS
    assign: list[int] = ASSIGN
    sums: list[int] = SUMS
    cnts: list[int] = CNTS
    seed: int = 5150
    i: int = 0
    while i < n_pts * dim:
        seed = (seed * 25173 + 13849) & 0xFFFF
        pts[i] = seed & 255
        i += 1
    c: int = 0
    while c < k_clusters:
        d: int = 0
        while d < dim:
            cents[c * dim + d] = pts[(c * 13) * dim + d]
            d += 1
        c += 1
    step: int = 0
    while step < 8:
        i = 0
        while i < k_clusters * dim:
            sums[i] = 0
            i += 1
        c = 0
        while c < k_clusters:
            cnts[c] = 0
            c += 1
        p: int = 0
        while p < n_pts:
            best_c: int = 0
            best_d: int = 100000000
            c = 0
            while c < k_clusters:
                dist: int = 0
                d = 0
                while d < dim:
                    diff: int = pts[p * dim + d] - cents[c * dim + d]
                    dist += diff * diff
                    d += 1
                if dist < best_d:
                    best_d = dist
                    best_c = c
                c += 1
            assign[p] = best_c
            cnts[best_c] = cnts[best_c] + 1
            d = 0
            while d < dim:
                idx: int = best_c * dim + d
                sums[idx] = sums[idx] + pts[p * dim + d]
                d += 1
            p += 1
        c = 0
        while c < k_clusters:
            if cnts[c] > 0:
                d = 0
                while d < dim:
                    cents[c * dim + d] = sums[c * dim + d] // cnts[c]
                    d += 1
            c += 1
        step += 1
    checksum: int = 0
    i = 0
    while i < k_clusters * dim:
        checksum = (checksum * 19 + cents[i]) % 16777213
        i += 1
    i = 0
    while i < n_pts:
        checksum = (checksum * 7 + assign[i]) % 16777213
        i += 1
    return checksum
