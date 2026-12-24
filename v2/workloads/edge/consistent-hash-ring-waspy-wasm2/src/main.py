def mix32(x: int) -> int:
    v: int = x & 1048575
    v = (v ^ (v >> 9)) & 1048575
    v = (v * 1597 + 51749) & 1048575
    v = (v ^ (v >> 7)) & 1048575
    return v


def bisect_ring(hashes: list[int], n: int, key: int) -> int:
    lo: int = 0
    hi: int = n
    while lo < hi:
        mid: int = (lo + hi) >> 1
        if hashes[mid] < key:
            lo = mid + 1
        else:
            hi = mid
    if lo == n:
        return 0
    return lo


def benchmark() -> int:
    num_shards: int = 16
    vnodes_per_shard: int = 4
    total_vnodes: int = num_shards * vnodes_per_shard
    ring_hash: list[int] = [0] * 64
    ring_shard: list[int] = [0] * 64
    counts: list[int] = [0] * 16

    idx: int = 0
    s: int = 0
    while s < num_shards:
        v: int = 0
        while v < vnodes_per_shard:
            h: int = mix32((s * 131 + v * 17 + 911) & 2147483647)
            ring_hash[idx] = h
            ring_shard[idx] = s
            idx = idx + 1
            v = v + 1
        s = s + 1

    # Insertion sort the virtual-node ring by hash
    i: int = 1
    while i < total_vnodes:
        kh: int = ring_hash[i]
        ks: int = ring_shard[i]
        j: int = i - 1
        while j >= 0 and ring_hash[j] > kh:
            ring_hash[j + 1] = ring_hash[j]
            ring_shard[j + 1] = ring_shard[j]
            j = j - 1
        ring_hash[j + 1] = kh
        ring_shard[j + 1] = ks
        i = i + 1

    # Route 1200 synthetic request keys via binary search
    req: int = 0
    seed: int = 246353424
    checksum: int = 0
    while req < 1200:
        seed = mix32(seed + req * 7)
        pos: int = bisect_ring(ring_hash, total_vnodes, seed)
        shard: int = ring_shard[pos]
        counts[shard] = counts[shard] + 1
        checksum = (checksum * 31 + shard + pos) % 16777213
        req = req + 1

    s = 0
    while s < num_shards:
        checksum = (checksum + counts[s] * (s + 3)) % 16777213
        s = s + 1
    return checksum
