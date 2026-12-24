def rendezvous_hash(req_hash: int, pool_id: int) -> int:
    h: int = (req_hash ^ ((pool_id * 1021) & 1048575)) & 1048575
    h = ((h ^ (h >> 9)) * 1597 + 51749) & 1048575
    h = (h ^ (h >> 7)) & 65535
    return h


def benchmark() -> int:
    num_pools: int = 12
    weights: list[int] = [0] * 12
    pool_ids: list[int] = [0] * 12
    routed: list[int] = [0] * 12

    p: int = 0
    while p < num_pools:
        pool_ids[p] = 1000 + p * 79
        # Canary pools have varied traffic weights (e.g. 5%, 10%, 50%, etc.)
        if p == 0:
            weights[p] = 50
        elif p == 1:
            weights[p] = 30
        elif p < 5:
            weights[p] = 15
        else:
            weights[p] = 4 + (p & 3)
        p = p + 1

    rng: int = 314159
    checksum: int = 0
    req: int = 0
    while req < 900:
        rng = (rng * 1597 + 51749) & 1048575
        best_pool: int = 0
        best_score: int = -1
        p = 0
        while p < num_pools:
            h: int = rendezvous_hash(rng, pool_ids[p])
            score: int = h * weights[p]
            if score > best_score:
                best_score = score
                best_pool = p
            p = p + 1
        routed[best_pool] = routed[best_pool] + 1
        checksum = (checksum * 31 + best_pool + (best_score & 1023)) % 16777213
        req = req + 1

    p = 0
    while p < num_pools:
        checksum = (checksum + routed[p] * (p * 11 + 7)) % 16777213
        p = p + 1
    return checksum
