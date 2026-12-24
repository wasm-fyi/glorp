def benchmark() -> int:
    # LZSS sliding ring window (size 64) greedy longest-match encoder
    win_size: int = 64
    win_mask: int = 63
    src_len: int = 192
    src: list[int] = [0] * src_len
    ring: list[int] = [0] * win_size
    checksum: int = 0
    pkt: int = 0
    while pkt < 40:
        seed: int = 8831 + pkt * 2027
        # Structured telemetry with repeating headers and sensor patterns
        i: int = 0
        while i < src_len:
            m: int = i & 15
            if m < 4:
                src[i] = 170 + m * 7
            elif m < 8:
                src[i] = (pkt + m * 13) & 255
            else:
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                src[i] = (seed >> 10) & 31
            i = i + 1
        i = 0
        while i < win_size:
            ring[i] = 0
            i = i + 1
        pos: int = 0
        rpos: int = 0
        tokens: int = 0
        saved: int = 0
        while pos < src_len:
            best_len: int = 0
            best_dist: int = 0
            max_dist: int = pos
            if max_dist > win_size - 1:
                max_dist = win_size - 1
            dist: int = 1
            while dist <= max_dist:
                mlen: int = 0
                while mlen < 15 and pos + mlen < src_len:
                    c_win: int = ring[(rpos - dist + mlen) & win_mask]
                    if dist <= mlen:
                        c_win = src[pos + mlen - dist]
                    if c_win != src[pos + mlen]:
                        break
                    mlen = mlen + 1
                if mlen > best_len:
                    best_len = mlen
                    best_dist = dist
                dist = dist + 1
            if best_len >= 3:
                k: int = 0
                while k < best_len:
                    ring[rpos] = src[pos + k]
                    rpos = (rpos + 1) & win_mask
                    k = k + 1
                pos = pos + best_len
                saved = saved + best_len - 2
                checksum = (checksum * 17 + (best_dist << 4) + best_len) % 16777213
            else:
                ring[rpos] = src[pos]
                rpos = (rpos + 1) & win_mask
                checksum = (checksum * 17 + src[pos] + 257) % 16777213
                pos = pos + 1
            tokens = tokens + 1
        checksum = (checksum * 29 + tokens * 13 + saved) % 16777213
        pkt = pkt + 1
    return checksum & 0x7FFFFFFF
