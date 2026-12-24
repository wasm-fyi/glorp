def benchmark() -> int:
    # Build Huffman tree for 32 symbols, derive bit lengths and canonical prefix codes
    nsym: int = 32
    max_nodes: int = 64
    weight: list[int] = [0] * max_nodes
    parent: list[int] = [0] * max_nodes
    used: list[int] = [0] * max_nodes
    lengths: list[int] = [0] * nsym
    bl_count: list[int] = [0] * 16
    next_code: list[int] = [0] * 16
    codes: list[int] = [0] * nsym
    checksum: int = 0
    hist: int = 0
    while hist < 64:
        seed: int = 7727 + hist * 3181
        i: int = 0
        while i < max_nodes:
            weight[i] = 0
            parent[i] = -1
            used[i] = 0
            i = i + 1
        i = 0
        while i < nsym:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            # Skewed frequency distribution
            w: int = 1 + (((seed >> 8) & 255) >> (i >> 3))
            weight[i] = w
            i = i + 1
        node_cnt: int = nsym
        step: int = 0
        while step < nsym - 1:
            m1: int = -1
            m2: int = -1
            i = 0
            while i < node_cnt:
                if used[i] == 0:
                    if m1 == -1 or weight[i] < weight[m1]:
                        m2 = m1
                        m1 = i
                    elif m2 == -1 or weight[i] < weight[m2]:
                        m2 = i
                i = i + 1
            used[m1] = 1
            used[m2] = 1
            weight[node_cnt] = weight[m1] + weight[m2]
            parent[m1] = node_cnt
            parent[m2] = node_cnt
            node_cnt = node_cnt + 1
            step = step + 1
        i = 0
        while i < 16:
            bl_count[i] = 0
            next_code[i] = 0
            i = i + 1
        i = 0
        while i < nsym:
            d: int = 0
            cur: int = i
            while parent[cur] != -1:
                cur = parent[cur]
                d = d + 1
            if d > 15:
                d = 15
            lengths[i] = d
            bl_count[d] = bl_count[d] + 1
            i = i + 1
        code: int = 0
        bits: int = 1
        while bits < 16:
            code = (code + bl_count[bits - 1]) << 1
            next_code[bits] = code
            bits = bits + 1
        i = 0
        while i < nsym:
            ln: int = lengths[i]
            codes[i] = next_code[ln]
            next_code[ln] = next_code[ln] + 1
            checksum = (checksum * 29 + codes[i] * 17 + ln) % 16777213
            i = i + 1
        hist = hist + 1
    return checksum & 0x7FFFFFFF
