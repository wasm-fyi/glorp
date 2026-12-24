def rfc1071_checksum(hdr: list[int], byte_len: int) -> int:
    acc: int = 0
    i: int = 0
    while i < byte_len:
        word: int = (hdr[i] << 8) | hdr[i + 1]
        acc += word
        i += 2
    while (acc >> 16) != 0:
        acc = (acc & 0xFFFF) + (acc >> 16)
    return (~acc) & 0xFFFF

def benchmark() -> int:
    n_pkts: int = 64
    hdr_len: int = 20
    hdr: list[int] = [0] * hdr_len
    seed: int = 8080
    verified: int = 0
    digest: int = 0
    p: int = 0
    while p < n_pkts:
        hdr[0] = 0x45
        hdr[1] = 0x00
        hdr[2] = 0x00
        hdr[3] = 40 + (p & 31)
        seed = (seed * 25173 + 13849) & 0xFFFF
        hdr[4] = (seed >> 8) & 0xFF
        hdr[5] = seed & 0xFF
        hdr[6] = 0x40
        hdr[7] = 0x00
        hdr[8] = 64
        hdr[9] = 6
        hdr[10] = 0
        hdr[11] = 0
        k: int = 12
        while k < 20:
            seed = (seed * 25173 + 13849) & 0xFFFF
            hdr[k] = (seed >> 8) & 0xFF
            k += 1
        csum: int = rfc1071_checksum(hdr, hdr_len)
        hdr[10] = (csum >> 8) & 0xFF
        hdr[11] = csum & 0xFF
        check: int = rfc1071_checksum(hdr, hdr_len)
        if check == 0:
            verified += 1
        digest = (digest * 37 + csum) % 16777213
        p += 1
    return (digest + verified * 1009) % 16777213
