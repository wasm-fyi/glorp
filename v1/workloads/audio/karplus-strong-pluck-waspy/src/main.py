def next_rand(seed: int) -> int:
    return ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF


def benchmark() -> int:
    delay_len: int = 96
    ring: list[int] = [0] * delay_len
    seed: int = 4219
    checksum: int = 0
    pluck: int = 0
    while pluck < 24:
        i: int = 0
        while i < delay_len:
            seed = next_rand(seed)
            ring[i] = ((seed >> 8) & 0x3FFF) - 8192
            i = i + 1
        pos: int = 0
        step: int = 0
        energy: int = 0
        while step < 512:
            nxt: int = pos + 1
            if nxt == delay_len:
                nxt = 0
            s0: int = ring[pos]
            s1: int = ring[nxt]
            # Averaging low-pass filter with 0.996 waveguide damping (255/256)
            avg: int = (s0 + s1) >> 1
            damped: int = (avg * 255) >> 8
            ring[pos] = damped
            pos = nxt
            if damped < 0:
                energy = (energy - damped) & 0x7FFFFFFF
            else:
                energy = (energy + damped) & 0x7FFFFFFF
            step = step + 1
        checksum = (checksum * 31 + energy + ring[0] + 16384) % 16777213
        pluck = pluck + 1
    return checksum & 0x7FFFFFFF
