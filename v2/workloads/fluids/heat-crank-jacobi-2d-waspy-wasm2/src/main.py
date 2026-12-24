def get_cell(grid: list[int], r: int, c: int) -> int:
    idx: int = (r << 5) + c
    w: int = grid[idx >> 1]
    if (idx & 1) == 0:
        return w & 32767
    return (w >> 15) & 32767


def set_cell(grid: list[int], r: int, c: int, val: int) -> int:
    idx: int = (r << 5) + c
    wi: int = idx >> 1
    w: int = grid[wi]
    v: int = val & 32767
    if (idx & 1) == 0:
        grid[wi] = (w & (32767 << 15)) | v
    else:
        grid[wi] = (w & 32767) | (v << 15)
    return 0


GRID: list[int] = [0] * 512
PREV_ROW: list[int] = [0] * 32
CURR_ROW: list[int] = [0] * 32


def benchmark() -> int:
    # 32x32 thermal grid packed 2 16-bit cells per int (512 ints) + 2 row buffers (64 ints)
    grid: list[int] = GRID
    prev_row: list[int] = PREV_ROW
    curr_row: list[int] = CURR_ROW

    # Dirichlet boundary conditions: hot top & left walls (4096), cool bottom & right (256)
    r: int = 0
    while r < 32:
        c: int = 0
        while c < 32:
            if r == 0 or c == 0:
                set_cell(grid, r, c, 4096)
            elif r == 31 or c == 31:
                set_cell(grid, r, c, 256)
            else:
                set_cell(grid, r, c, 1024)
            c = c + 1
        r = r + 1

    # 16 Jacobi 5-point stencil iterations with 2-row rolling buffer
    it: int = 0
    while it < 16:
        c = 0
        while c < 32:
            prev_row[c] = get_cell(grid, 0, c)
            c = c + 1
        r = 1
        while r < 31:
            c = 0
            while c < 32:
                curr_row[c] = get_cell(grid, r, c)
                c = c + 1
            c = 1
            while c < 31:
                up: int = prev_row[c]
                dn: int = get_cell(grid, r + 1, c)
                lt: int = curr_row[c - 1]
                rt: int = curr_row[c + 1]
                ctr: int = curr_row[c]
                # Crank-Jacobi damped 5-point update: (4*ctr + up + dn + lt + rt) >> 3
                nxt: int = (ctr * 4 + up + dn + lt + rt) >> 3
                set_cell(grid, r, c, nxt)
                c = c + 1
            c = 0
            while c < 32:
                prev_row[c] = curr_row[c]
                c = c + 1
            r = r + 1
        it = it + 1

    checksum: int = 0
    r = 0
    while r < 32:
        c = 0
        while c < 32:
            checksum = (checksum * 17 + get_cell(grid, r, c)) % 16777213
            c = c + 1
        r = r + 1
    return checksum
