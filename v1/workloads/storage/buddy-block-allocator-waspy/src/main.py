def buddy_alloc(tree: list[int], target_size: int) -> int:
    if tree[1] < target_size:
        return -1
    idx: int = 1
    node_size: int = 64
    while node_size > target_size:
        left: int = idx << 1
        right: int = left | 1
        if tree[left] >= target_size:
            idx = left
        else:
            idx = right
        node_size = node_size >> 1
    tree[idx] = 0
    cur: int = idx >> 1
    while cur >= 1:
        lv: int = tree[cur << 1]
        rv: int = tree[(cur << 1) | 1]
        tree[cur] = lv if lv > rv else rv
        cur = cur >> 1
    return idx


def buddy_free(tree: list[int], idx: int, block_size: int) -> None:
    tree[idx] = block_size
    cur: int = idx >> 1
    ns: int = block_size
    while cur >= 1:
        lv: int = tree[cur << 1]
        rv: int = tree[(cur << 1) | 1]
        if lv == ns and rv == ns:
            tree[cur] = ns << 1
        else:
            tree[cur] = lv if lv > rv else rv
        ns = ns << 1
        cur = cur >> 1


def benchmark() -> int:
    # Complete binary tree for 64-unit arena: indices 1..127
    tree: list[int] = [0] * 128
    live_idx: list[int] = [0] * 32
    live_sz: list[int] = [0] * 32

    # Initialize buddy tree capacities
    node_sz: int = 64
    level_start: int = 1
    while level_start < 128:
        i: int = level_start
        while i < (level_start << 1):
            tree[i] = node_sz
            i = i + 1
        level_start = level_start << 1
        node_sz = node_sz >> 1

    i = 0
    while i < 32:
        live_idx[i] = -1
        live_sz[i] = 0
        i = i + 1

    seed: int = 38197
    alloc_ok: int = 0
    alloc_fail: int = 0
    frees: int = 0
    checksum: int = 0

    step: int = 0
    while step < 800:
        seed = (seed * 1657 + 14717) & 0x7FFF
        slot: int = seed & 31
        if live_idx[slot] != -1:
            buddy_free(tree, live_idx[slot], live_sz[slot])
            live_idx[slot] = -1
            live_sz[slot] = 0
            frees = frees + 1
        else:
            order: int = (seed >> 5) & 3
            sz: int = 1 << order
            node: int = buddy_alloc(tree, sz)
            if node != -1:
                live_idx[slot] = node
                live_sz[slot] = sz
                alloc_ok = alloc_ok + 1
                checksum = (checksum * 31 + node * 7 + sz) % 16777213
            else:
                alloc_fail = alloc_fail + 1
        step = step + 1

    i = 0
    while i < 32:
        if live_idx[i] != -1:
            buddy_free(tree, live_idx[i], live_sz[i])
        i = i + 1
    return (checksum + alloc_ok * 19 + alloc_fail * 7 + frees * 3 + tree[1]) % 16777213
