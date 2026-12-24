def benchmark() -> int:
    # Monotonic circular deques (capacity 64, window 32) over 4,096 streamed readings
    cap: int = 64
    mask: int = 63
    win: int = 32
    max_idx: list[int] = [0] * cap
    max_val: list[int] = [0] * cap
    min_idx: list[int] = [0] * cap
    min_val: list[int] = [0] * cap

    max_h: int = 0
    max_t: int = 0
    min_h: int = 0
    min_t: int = 0

    seed: int = 13907
    checksum: int = 0
    i: int = 0
    while i < 4096:
        seed = (seed * 1601 + 24593) & 0x7FFF
        v: int = (seed & 2047) + ((i & 63) * 5)

        # Pop smaller elements from back of max-deque
        while max_t != max_h:
            back: int = (max_t - 1) & mask
            if max_val[back] <= v:
                max_t = back
            else:
                break
        max_idx[max_t] = i
        max_val[max_t] = v
        max_t = (max_t + 1) & mask
        if max_idx[max_h] <= i - win:
            max_h = (max_h + 1) & mask

        # Pop larger elements from back of min-deque
        while min_t != min_h:
            back2: int = (min_t - 1) & mask
            if min_val[back2] >= v:
                min_t = back2
            else:
                break
        min_idx[min_t] = i
        min_val[min_t] = v
        min_t = (min_t + 1) & mask
        if min_idx[min_h] <= i - win:
            min_h = (min_h + 1) & mask

        if i >= win - 1:
            span: int = max_val[max_h] - min_val[min_h]
            checksum = (checksum * 29 + span + max_val[max_h]) % 16777213
        i = i + 1

    return checksum
