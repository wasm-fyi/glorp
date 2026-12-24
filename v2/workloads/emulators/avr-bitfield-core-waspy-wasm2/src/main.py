def benchmark() -> int:
    # 8-bit AVR-style core: 32 general-purpose registers, 128B SRAM, SREG flags
    r: list[int] = [0] * 32
    sram: list[int] = [0] * 128

    # Initialize SRAM with synthetic sensor bytes
    i: int = 0
    while i < 128:
        sram[i] = (i * 53 + 17) & 255
        i = i + 1

    # SREG bit flags: C=1, Z=2, N=4, V=8
    carry: int = 0
    zero: int = 0
    neg: int = 0
    ovf: int = 0
    flag_events: int = 0

    round_idx: int = 0
    while round_idx < 12:
        r[0] = (round_idx * 19 + 7) & 255
        r[1] = (round_idx * 31 + 3) & 255
        r[2] = 0
        idx: int = 0
        while idx < 128:
            b: int = sram[idx]
            # ADD R0, b
            s: int = r[0] + b
            c_out: int = 1 if s > 255 else 0
            res: int = s & 255
            ovf = 1 if (((~(r[0] ^ b)) & (r[0] ^ res) & 128) != 0) else 0
            carry = c_out
            zero = 1 if res == 0 else 0
            neg = 1 if (res & 128) != 0 else 0
            r[0] = res

            # ADC R1, R0
            s2: int = r[1] + r[0] + carry
            carry = 1 if s2 > 255 else 0
            r[1] = s2 & 255

            # ROR R1 (rotate right through carry)
            old_c: int = carry
            carry = r[1] & 1
            r[1] = ((r[1] >> 1) | (old_c << 7)) & 255

            # LSL R2 + EOR
            carry = (r[2] >> 7) & 1
            r[2] = ((r[2] << 1) & 255) ^ r[1]

            # Store updated byte back to SRAM
            sram[idx] = (r[0] ^ r[2]) & 255
            if carry == 1 or ovf == 1 or neg == 1 or zero == 1:
                flag_events = flag_events + (carry + (zero << 1) + (neg << 2) + (ovf << 3))
            idx = idx + 1
        round_idx = round_idx + 1

    checksum: int = flag_events % 16777213
    i = 0
    while i < 128:
        checksum = (checksum * 13 + sram[i]) % 16777213
        i = i + 1
    return (checksum + r[0] * 7 + r[1] * 11 + r[2] * 17) % 16777213
