def benchmark() -> int:
    # Small integer-scaled LP simplex tableau: 4 constraints + 1 objective row, 9 cols
    # Columns: x0, x1, x2, x3, s0, s1, s2, s3, rhs (scaled by 256)
    rows: int = 5
    cols: int = 9
    tab: list[int] = [0] * (rows * cols)
    seed: int = 41117
    checksum: int = 0

    trial: int = 0
    while trial < 64:
        i: int = 0
        while i < rows * cols:
            tab[i] = 0
            i = i + 1

        r: int = 0
        while r < 4:
            c: int = 0
            while c < 4:
                seed = (seed * 1321 + 19937) & 0x7FFF
                tab[r * cols + c] = ((seed & 7) + 1) << 6
                c = c + 1
            tab[r * cols + (4 + r)] = 256
            seed = (seed * 1321 + 19937) & 0x7FFF
            tab[r * cols + 8] = (20 + (seed & 31)) << 8
            r = r + 1

        c = 0
        while c < 4:
            seed = (seed * 1321 + 19937) & 0x7FFF
            tab[4 * cols + c] = -(((seed & 15) + 3) << 6)
            c = c + 1

        # Up to 6 bounded simplex pivot iterations
        piv: int = 0
        while piv < 6:
            enter: int = -1
            min_obj: int = 0
            c = 0
            while c < 8:
                v: int = tab[4 * cols + c]
                if v < min_obj:
                    min_obj = v
                    enter = c
                c = c + 1
            if enter == -1:
                break

            leave: int = -1
            best_ratio: int = 1000000000
            r = 0
            while r < 4:
                a: int = tab[r * cols + enter]
                if a > 0:
                    ratio: int = (tab[r * cols + 8] << 6) // a
                    if ratio < best_ratio:
                        best_ratio = ratio
                        leave = r
                r = r + 1
            if leave == -1:
                break

            pv: int = tab[leave * cols + enter]
            c = 0
            while c < cols:
                tab[leave * cols + c] = (tab[leave * cols + c] << 8) // pv
                c = c + 1

            r = 0
            while r < rows:
                if r != leave:
                    fac: int = tab[r * cols + enter]
                    if fac != 0:
                        c = 0
                        while c < cols:
                            tab[r * cols + c] = tab[r * cols + c] - ((fac * tab[leave * cols + c]) >> 8)
                            c = c + 1
                r = r + 1
            piv = piv + 1

        obj_val: int = tab[4 * cols + 8]
        if obj_val < 0:
            obj_val = -obj_val
        checksum = (checksum * 31 + (obj_val & 0xFFFF) + piv) % 16777213
        trial = trial + 1

    return checksum
