def sift_down(h_rev: list[int], h_grp: list[int], size: int, idx: int) -> int:
    i: int = idx
    while True:
        left: int = i * 2 + 1
        right: int = left + 1
        smallest: int = i
        if left < size and h_rev[left] < h_rev[smallest]:
            smallest = left
        if right < size and h_rev[right] < h_rev[smallest]:
            smallest = right
        if smallest == i:
            break
        tr: int = h_rev[i]
        tg: int = h_grp[i]
        h_rev[i] = h_rev[smallest]
        h_grp[i] = h_grp[smallest]
        h_rev[smallest] = tr
        h_grp[smallest] = tg
        i = smallest
    return 0


def benchmark() -> int:
    ngroups: int = 128
    k: int = 12
    rev: list[int] = [0] * ngroups
    h_rev: list[int] = [0] * k
    h_grp: list[int] = [0] * k
    checksum: int = 0
    batch: int = 0
    while batch < 48:
        i: int = 0
        while i < ngroups:
            rev[i] = 0
            i = i + 1
        seed: int = 6203 + batch * 4799
        ord_i: int = 0
        while ord_i < 600:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            g: int = (seed >> 8) & 127
            amt: int = 10 + ((seed >> 8) & 255)
            rev[g] = rev[g] + amt
            ord_i = ord_i + 1
        hsize: int = 0
        g = 0
        while g < ngroups:
            r: int = rev[g]
            if hsize < k:
                h_rev[hsize] = r
                h_grp[hsize] = g
                # Sift up
                c: int = hsize
                hsize = hsize + 1
                while c > 0:
                    p: int = (c - 1) >> 1
                    if h_rev[c] < h_rev[p]:
                        tr: int = h_rev[c]
                        tg: int = h_grp[c]
                        h_rev[c] = h_rev[p]
                        h_grp[c] = h_grp[p]
                        h_rev[p] = tr
                        h_grp[p] = tg
                        c = p
                    else:
                        break
            elif r > h_rev[0]:
                h_rev[0] = r
                h_grp[0] = g
                sift_down(h_rev, h_grp, hsize, 0)
            g = g + 1
        # Pop heap in ascending order of top-K
        while hsize > 0:
            checksum = (checksum * 29 + h_rev[0] * 13 + h_grp[0]) % 16777213
            hsize = hsize - 1
            h_rev[0] = h_rev[hsize]
            h_grp[0] = h_grp[hsize]
            sift_down(h_rev, h_grp, hsize, 0)
        batch = batch + 1
    return checksum & 0x7FFFFFFF
