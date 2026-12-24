def cas(w: list[int], i: int, j: int) -> int:
    if w[i] > w[j]:
        t: int = w[i]
        w[i] = w[j]
        w[j] = t
    return 0


def median9(w: list[int]) -> int:
    # 19-comparator optimal 9-element median sorting network
    cas(w, 1, 2)
    cas(w, 4, 5)
    cas(w, 7, 8)
    cas(w, 0, 1)
    cas(w, 3, 4)
    cas(w, 6, 7)
    cas(w, 1, 2)
    cas(w, 4, 5)
    cas(w, 7, 8)
    cas(w, 0, 3)
    cas(w, 5, 8)
    cas(w, 4, 7)
    cas(w, 3, 6)
    cas(w, 1, 4)
    cas(w, 2, 5)
    cas(w, 4, 7)
    cas(w, 4, 2)
    cas(w, 6, 4)
    cas(w, 4, 2)
    return w[4]


def gen_noisy_row(buf: list[int], r: int, width: int) -> int:
    c: int = 0
    while c < width:
        base: int = (r * 4 + c * 3) & 255
        # Deterministic salt-and-pepper impulses (~12% pixels)
        h: int = ((r * 73 + c * 137 + 19) ^ (r * c)) & 31
        if h == 0 or h == 1:
            buf[c] = 0
        elif h == 2 or h == 3:
            buf[c] = 255
        else:
            buf[c] = base
        c = c + 1
    return 0


def benchmark() -> int:
    # 48x48 grayscale raster denoised via streaming 3-row buffer + 9-element sorting network
    w: int = 48
    h: int = 48
    r0: list[int] = [0] * 48
    r1: list[int] = [0] * 48
    r2: list[int] = [0] * 48
    win: list[int] = [0] * 9

    gen_noisy_row(r0, 0, w)
    gen_noisy_row(r1, 1, w)

    checksum: int = 0
    removed_spikes: int = 0
    r: int = 1
    while r < h - 1:
        gen_noisy_row(r2, r + 1, w)
        c: int = 1
        while c < w - 1:
            win[0] = r0[c - 1]
            win[1] = r0[c]
            win[2] = r0[c + 1]
            win[3] = r1[c - 1]
            win[4] = r1[c]
            win[5] = r1[c + 1]
            win[6] = r2[c - 1]
            win[7] = r2[c]
            win[8] = r2[c + 1]
            med: int = median9(win)
            diff: int = r1[c] - med
            if diff < 0:
                diff = -diff
            if diff > 40:
                removed_spikes = removed_spikes + 1
            checksum = (checksum * 17 + med) % 16777213
            c = c + 1

        # Rotate streaming row buffers
        c = 0
        while c < w:
            r0[c] = r1[c]
            r1[c] = r2[c]
            c = c + 1
        r = r + 1

    return (checksum + removed_spikes * 31) % 16777213
