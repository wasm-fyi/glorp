def benchmark() -> int:
    cap: int = 64
    tags: list[int] = [0] * cap
    prev: list[int] = [0] * cap
    nxt: list[int] = [0] * cap
    dirty: list[int] = [0] * cap

    i: int = 0
    while i < cap:
        tags[i] = -1
        prev[i] = i - 1
        nxt[i] = i + 1 if i + 1 < cap else -1
        dirty[i] = 0
        i = i + 1
    head: int = 0
    tail: int = cap - 1

    seed: int = 51347
    hits: int = 0
    evictions: int = 0
    flushes: int = 0
    step: int = 0
    while step < 1600:
        seed = (seed * 1733 + 12345) & 0x7FFF
        r: int = seed & 1023
        # Zipfian-like skewed page access across 256 pages
        if r < 512:
            page_id: int = seed & 15
        elif r < 832:
            page_id = 16 + (seed & 31)
        else:
            page_id = 48 + (seed & 207)
        is_write: int = 1 if (seed & 128) != 0 else 0

        # Search frames for page_id
        found: int = -1
        f: int = 0
        while f < cap:
            if tags[f] == page_id:
                found = f
                break
            f = f + 1

        if found != -1:
            hits = hits + 1
            if is_write == 1:
                dirty[found] = 1
            # Move found to head
            if found != head:
                p: int = prev[found]
                n: int = nxt[found]
                if p != -1:
                    nxt[p] = n
                if n != -1:
                    prev[n] = p
                else:
                    tail = p
                prev[found] = -1
                nxt[found] = head
                prev[head] = found
                head = found
        else:
            # Evict tail
            vic: int = tail
            if tags[vic] != -1:
                evictions = evictions + 1
                if dirty[vic] == 1:
                    flushes = flushes + 1
            tags[vic] = page_id
            dirty[vic] = is_write
            if vic != head:
                p2: int = prev[vic]
                nxt[p2] = -1
                tail = p2
                prev[vic] = -1
                nxt[vic] = head
                prev[head] = vic
                head = vic
        step = step + 1

    checksum: int = (hits * 1009 + evictions * 131 + flushes * 17) % 16777213
    cur: int = head
    while cur != -1:
        checksum = (checksum * 31 + (tags[cur] + 2)) % 16777213
        cur = nxt[cur]
    return checksum
