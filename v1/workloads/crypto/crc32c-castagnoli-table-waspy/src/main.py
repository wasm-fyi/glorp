def benchmark() -> int:
    # Castagnoli CRC-32C reversed polynomial 0x82F63B78 == -2097792136 (signed i32)
    poly: int = -2097792136
    table: list[int] = [0] * 256
    i: int = 0
    while i < 256:
        crc: int = i
        b: int = 0
        while b < 8:
            shr: int = (crc >> 1) & 0x7FFFFFFF
            if (crc & 1) != 0:
                crc = shr ^ poly
            else:
                crc = shr
            b = b + 1
        table[i] = crc
        i = i + 1
    buf: list[int] = [0] * 128
    checksum: int = 0
    chunk: int = 0
    while chunk < 160:
        seed: int = (4093 + chunk * 997) & 0xFFFFF
        i = 0
        while i < 128:
            seed = (seed * 1105 + 12345) & 0xFFFFF
            buf[i] = (seed >> 10) & 255
            i = i + 1
        c: int = -1
        i = 0
        while i < 128:
            idx: int = (c ^ buf[i]) & 255
            c = ((c >> 8) & 0x00FFFFFF) ^ table[idx]
            i = i + 1
        final_crc: int = (c ^ -1) & 0x7FFFFFFF
        checksum = (checksum * 31 + (final_crc % 16777213)) % 16777213
        chunk = chunk + 1
    return checksum & 0x7FFFFFFF
