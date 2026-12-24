def hash_kmer(code: int) -> int:
    x: int = ((code ^ (code >> 11)) & 0x7FFF) * 40503
    x = x & 0x7FFFFFFF
    return (x ^ (x >> 13)) & 0x7FFFFFFF


SEQ: list[int] = [0] * 256
HASHES: list[int] = [0] * 256


def benchmark() -> int:
    seq_len: int = 256
    seq: list[int] = SEQ
    k: int = 9
    win: int = 12
    kmask: int = (1 << (2 * k)) - 1
    hashes: list[int] = HASHES
    checksum: int = 0
    read_id: int = 0
    while read_id < 24:
        seed: int = 1337 + read_id * 9973
        i: int = 0
        while i < seq_len:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            seq[i] = (seed >> 10) & 3
            i = i + 1
        fwd: int = 0
        rev: int = 0
        num_kmers: int = 0
        i = 0
        while i < seq_len:
            b: int = seq[i]
            comp: int = 3 - b
            fwd = ((fwd << 2) | b) & kmask
            rev = (rev >> 2) | (comp << (2 * (k - 1)))
            if i >= k - 1:
                canon: int = fwd
                if rev < canon:
                    canon = rev
                hashes[num_kmers] = hash_kmer(canon)
                num_kmers = num_kmers + 1
            i = i + 1
        last_min_pos: int = -1
        w: int = 0
        while w <= num_kmers - win:
            min_h: int = hashes[w]
            min_p: int = w
            j: int = 1
            while j < win:
                if hashes[w + j] < min_h:
                    min_h = hashes[w + j]
                    min_p = w + j
                j = j + 1
            if min_p != last_min_pos:
                checksum = (checksum * 31 + (min_h & 0xFFFF) + min_p) % 16777213
                last_min_pos = min_p
            w = w + 1
        read_id = read_id + 1
    return checksum & 0x7FFFFFFF
