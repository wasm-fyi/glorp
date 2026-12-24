TRAIN_X: list[int] = [0] * 480
TRAIN_Y: list[int] = [0] * 80
QUERY_X: list[int] = [0] * 192
TOP_D: list[int] = [0] * 5
TOP_C: list[int] = [0] * 5
VOTES: list[int] = [0] * 4


def benchmark() -> int:
    n_train: int = 80
    n_query: int = 32
    dim: int = 6
    n_classes: int = 4
    k_top: int = 5
    train_x: list[int] = TRAIN_X
    train_y: list[int] = TRAIN_Y
    query_x: list[int] = QUERY_X
    seed: int = 3331
    i: int = 0
    while i < n_train:
        cls: int = i & 3
        train_y[i] = cls
        d: int = 0
        while d < dim:
            seed = (seed * 25173 + 13849) & 0xFFFF
            train_x[i * dim + d] = cls * 40 + (seed & 63)
            d += 1
        i += 1
    i = 0
    while i < n_query * dim:
        seed = (seed * 25173 + 13849) & 0xFFFF
        query_x[i] = seed & 255
        i += 1
    top_d: list[int] = TOP_D
    top_c: list[int] = TOP_C
    votes: list[int] = VOTES
    checksum: int = 0
    q: int = 0
    while q < n_query:
        j: int = 0
        while j < k_top:
            top_d[j] = 1000000
            top_c[j] = 0
            j += 1
        t: int = 0
        while t < n_train:
            dist: int = 0
            d = 0
            while d < dim:
                diff: int = query_x[q * dim + d] - train_x[t * dim + d]
                if diff < 0:
                    diff = -diff
                dist += diff
                d += 1
            if dist < top_d[k_top - 1]:
                pos: int = k_top - 1
                while pos > 0 and dist < top_d[pos - 1]:
                    top_d[pos] = top_d[pos - 1]
                    top_c[pos] = top_c[pos - 1]
                    pos -= 1
                top_d[pos] = dist
                top_c[pos] = train_y[t]
            t += 1
        c: int = 0
        while c < n_classes:
            votes[c] = 0
            c += 1
        j = 0
        while j < k_top:
            cls = top_c[j]
            votes[cls] = votes[cls] + 1
            j += 1
        best_cls: int = 0
        best_v: int = -1
        c = 0
        while c < n_classes:
            if votes[c] > best_v:
                best_v = votes[c]
                best_cls = c
            c += 1
        checksum = (checksum * 17 + best_cls * 31 + top_d[0]) % 16777213
        q += 1
    return checksum
