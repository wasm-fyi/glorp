def popcount9(m: int) -> int:
    c: int = 0
    x: int = m
    while x > 0:
        x = x & (x - 1)
        c = c + 1
    return c


def solve_sudoku(grid: list[int], row_m: list[int], col_m: list[int], box_m: list[int]) -> int:
    best_idx: int = -1
    best_cnt: int = 10
    best_mask: int = 0
    i: int = 0
    while i < 81:
        if grid[i] == 0:
            r: int = i // 9
            c: int = i % 9
            b: int = (r // 3) * 3 + (c // 3)
            used: int = row_m[r] | col_m[c] | box_m[b]
            avail: int = 511 ^ used
            if avail == 0:
                return 0
            cnt: int = popcount9(avail)
            if cnt < best_cnt:
                best_cnt = cnt
                best_idx = i
                best_mask = avail
                if cnt == 1:
                    break
        i = i + 1

    if best_idx == -1:
        return 1

    r2: int = best_idx // 9
    c2: int = best_idx % 9
    b2: int = (r2 // 3) * 3 + (c2 // 3)
    m: int = best_mask
    while m > 0:
        bit: int = m & (-m)
        m = m ^ bit
        d: int = 1
        tmp: int = bit
        while tmp > 1:
            tmp = tmp >> 1
            d = d + 1
        grid[best_idx] = d
        row_m[r2] = row_m[r2] | bit
        col_m[c2] = col_m[c2] | bit
        box_m[b2] = box_m[b2] | bit
        if solve_sudoku(grid, row_m, col_m, box_m) == 1:
            return 1
        grid[best_idx] = 0
        row_m[r2] = row_m[r2] ^ bit
        col_m[c2] = col_m[c2] ^ bit
        box_m[b2] = box_m[b2] ^ bit
    return 0


def benchmark() -> int:
    # Classic deterministic 9x9 Sudoku puzzle
    base: list[int] = [
        5, 3, 0, 0, 7, 0, 0, 0, 0,
        6, 0, 0, 1, 9, 5, 0, 0, 0,
        0, 9, 8, 0, 0, 0, 0, 6, 0,
        8, 0, 0, 0, 6, 0, 0, 0, 3,
        4, 0, 0, 8, 0, 3, 0, 0, 1,
        7, 0, 0, 0, 2, 0, 0, 0, 6,
        0, 6, 0, 0, 0, 0, 2, 8, 0,
        0, 0, 0, 4, 1, 9, 0, 0, 5,
        0, 0, 0, 0, 8, 0, 0, 7, 9,
    ]
    grid: list[int] = [0] * 81
    row_m: list[int] = [0] * 9
    col_m: list[int] = [0] * 9
    box_m: list[int] = [0] * 9

    checksum: int = 0
    perm: int = 0
    while perm < 6:
        i: int = 0
        while i < 9:
            row_m[i] = 0
            col_m[i] = 0
            box_m[i] = 0
            i = i + 1
        i = 0
        while i < 81:
            v: int = base[i]
            if v > 0:
                v = ((v - 1 + perm) % 9) + 1
                bit: int = 1 << (v - 1)
                r: int = i // 9
                c: int = i % 9
                b: int = (r // 3) * 3 + (c // 3)
                row_m[r] = row_m[r] | bit
                col_m[c] = col_m[c] | bit
                box_m[b] = box_m[b] | bit
            grid[i] = v
            i = i + 1

        solved: int = solve_sudoku(grid, row_m, col_m, box_m)
        if solved == 1:
            i = 0
            while i < 81:
                checksum = (checksum * 13 + grid[i]) % 16777213
                i = i + 1
        perm = perm + 1

    return checksum
