def benchmark() -> int:
    # Algorithm-R reservoir sampling of size k=32 over streams of 512 items
    k: int = 32
    res: list[int] = [0] * k
    checksum: int = 0
    stream: int = 0
    while stream < 64:
        seed: int = 9901 + stream * 5119
        i: int = 0
        while i < 512:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            item: int = ((seed >> 8) ^ (i * 40503)) & 0xFFFF
            if i < k:
                res[i] = item
            else:
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                j: int = (seed >> 8) % (i + 1)
                if j < k:
                    res[j] = item
            i = i + 1
        h: int = 21661361
        i = 0
        while i < k:
            h = (((h ^ res[i]) & 0xFFFF) * 16777 + (h >> 12)) & 0x7FFFFFFF
            i = i + 1
        checksum = (checksum * 29 + (h % 16777213)) % 16777213
        stream = stream + 1
    return checksum & 0x7FFFFFFF
