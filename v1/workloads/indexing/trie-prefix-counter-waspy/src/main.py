CHILDREN: list[int] = [-1] * 480
SUB_CNT: list[int] = [0] * 80
END_CNT: list[int] = [0] * 80

def benchmark() -> int:
    alpha: int = 6
    max_nodes: int = 80
    children: list[int] = CHILDREN
    sub_cnt: list[int] = SUB_CNT
    end_cnt: list[int] = END_CNT
    ri: int = 0
    while ri < 480:
        children[ri] = -1
        ri += 1
    ri = 0
    while ri < 80:
        sub_cnt[ri] = 0
        end_cnt[ri] = 0
        ri += 1
    node_count: int = 1
    seed: int = 2025
    t: int = 0
    while t < 240:
        tok_len: int = 3 + (t & 3)
        curr: int = 0
        sub_cnt[0] = sub_cnt[0] + 1
        k: int = 0
        while k < tok_len:
            seed = (seed * 25173 + 13849) & 0xFFFF
            ch: int = (seed >> 10) % alpha
            edge_idx: int = curr * alpha + ch
            nxt: int = children[edge_idx]
            if nxt == -1:
                if node_count < max_nodes:
                    nxt = node_count
                    node_count += 1
                    children[edge_idx] = nxt
                else:
                    nxt = 0
            curr = nxt
            sub_cnt[curr] = sub_cnt[curr] + 1
            k += 1
        end_cnt[curr] = end_cnt[curr] + 1
        t += 1
    acc: int = 0
    p0: int = 0
    while p0 < alpha:
        n1: int = children[p0]
        if n1 != -1:
            acc = (acc + sub_cnt[n1] * (p0 + 1)) % 16777213
            p1: int = 0
            while p1 < alpha:
                n2: int = children[n1 * alpha + p1]
                if n2 != -1:
                    acc = (acc * 7 + sub_cnt[n2] + end_cnt[n2] * 3) % 16777213
                p1 += 1
        p0 += 1
    return (acc + node_count * 17) % 16777213
