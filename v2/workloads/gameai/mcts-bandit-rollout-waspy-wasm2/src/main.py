def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) >> 1
    while y < x:
        x = y
        y = (x + n // x) >> 1
    return x


def ilog2_scaled(n: int) -> int:
    # Approximate ln(n) * 64 using integer bit length
    if n <= 1:
        return 1
    b: int = 0
    t: int = n
    while t > 1:
        t = t >> 1
        b = b + 1
    return b * 44 + 16


def benchmark() -> int:
    # 4-level ternary game tree: 1 + 3 + 9 + 27 + 81 = 121 nodes
    num_nodes: int = 121
    visits: list[int] = [0] * 121
    value_sum: list[int] = [0] * 121
    leaf_prior: list[int] = [0] * 121
    path: list[int] = [0] * 8

    # Deterministic hidden payoff distribution at every node
    i: int = 0
    while i < num_nodes:
        leaf_prior[i] = ((i * 73 + 29) ^ (i << 3)) & 255
        i = i + 1

    rng: int = 998877
    sim: int = 0
    while sim < 600:
        node: int = 0
        depth: int = 0
        path[0] = 0
        depth = 1

        # Selection down to leaf (nodes 40..120 have no children)
        while node < 40:
            first_child: int = node * 3 + 1
            best_c: int = first_child
            best_ucb: int = -1
            parent_log: int = ilog2_scaled(visits[node] + 1)

            c_off: int = 0
            while c_off < 3:
                c: int = first_child + c_off
                vc: int = visits[c]
                if vc == 0:
                    best_c = c
                    break
                # Fixed-point UCB1: mean (0..1024) + C * sqrt(ln(N) / n)
                mean: int = (value_sum[c] * 4) // vc
                expl: int = isqrt((parent_log * 4096) // vc)
                ucb: int = mean + expl
                if ucb > best_ucb:
                    best_ucb = ucb
                    best_c = c
                c_off = c_off + 1

            node = best_c
            path[depth] = node
            depth = depth + 1

        # Deterministic rollout evaluation at selected leaf
        rng = (rng * 1597 + 51749) & 1048575
        noise: int = (rng >> 12) & 63
        reward: int = (leaf_prior[node] + noise) >> 1  # 0..159

        # Backpropagation along path
        k: int = 0
        while k < depth:
            nd: int = path[k]
            visits[nd] = visits[nd] + 1
            value_sum[nd] = value_sum[nd] + reward
            k = k + 1
        sim = sim + 1

    # Select best root action by visit count
    best_act: int = 1
    if visits[2] > visits[best_act]:
        best_act = 2
    if visits[3] > visits[best_act]:
        best_act = 3

    checksum: int = best_act * 1009
    i = 0
    while i < num_nodes:
        checksum = (checksum * 17 + visits[i] * 3 + (value_sum[i] & 4095)) % 16777213
        i = i + 1
    return checksum
