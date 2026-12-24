def benchmark() -> int:
    n_classes: int = 8
    vocab: int = 32
    n_docs: int = 48
    priors: list[int] = [0] * n_classes
    ll_table: list[int] = [0] * (n_classes * vocab)
    seed: int = 2718
    c: int = 0
    while c < n_classes:
        seed = (seed * 25173 + 13849) & 0xFFFF
        priors[c] = -200 - (seed & 63)
        w: int = 0
        while w < vocab:
            seed = (seed * 25173 + 13849) & 0xFFFF
            # Negative integer log-likelihoods
            ll_table[c * vocab + w] = -10 - (seed & 127)
            w += 1
        c += 1
    bow: list[int] = [0] * vocab
    checksum: int = 0
    d: int = 0
    while d < n_docs:
        w = 0
        while w < vocab:
            bow[w] = 0
            w += 1
        t: int = 0
        while t < 24:
            seed = (seed * 25173 + 13849) & 0xFFFF
            tok: int = (seed + d * 3) & 31
            bow[tok] = bow[tok] + 1
            t += 1
        best_c: int = 0
        best_s: int = -100000000
        second_s: int = -100000000
        c = 0
        while c < n_classes:
            score: int = priors[c]
            base: int = c * vocab
            w = 0
            while w < vocab:
                cnt: int = bow[w]
                if cnt > 0:
                    score += cnt * ll_table[base + w]
                w += 1
            if score > best_s:
                second_s = best_s
                best_s = score
                best_c = c
            elif score > second_s:
                second_s = score
            c += 1
        margin: int = best_s - second_s
        checksum = (checksum * 31 + best_c * 13 + margin) % 16777213
        d += 1
    return checksum
