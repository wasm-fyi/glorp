def get_bit(rows: list[int], r: int, c: int) -> int:
    return (rows[r] >> c) & 1


ROWS: list[int] = [0] * 24
NXT: list[int] = [0] * 24
VIS: list[int] = [0] * 24
QUEUE: list[int] = [0] * 576


def benchmark() -> int:
    # 24x24 cavern map packed as 24 24-bit row bitmasks
    rows: list[int] = ROWS
    nxt: list[int] = NXT
    vis: list[int] = VIS
    queue: list[int] = QUEUE
    z: int = 0
    while z < 24:
        vis[z] = 0
        z = z + 1

    rng: int = 654323
    # Initialize ~46% walls with solid borders
    r: int = 0
    while r < 24:
        mask: int = 0
        c: int = 0
        while c < 24:
            if r == 0 or r == 23 or c == 0 or c == 23:
                mask = mask | (1 << c)
            else:
                rng = (rng * 1597 + 51749) & 1048575
                if ((rng >> 8) % 100) < 46:
                    mask = mask | (1 << c)
            c = c + 1
        rows[r] = mask
        r = r + 1

    # 5 smoothing passes of B5678/S45678 cellular automata
    gen: int = 0
    while gen < 5:
        nxt[0] = (1 << 24) - 1
        nxt[23] = (1 << 24) - 1
        r = 1
        while r < 23:
            rmask: int = 1 | (1 << 23)
            c = 1
            while c < 23:
                nb: int = 0
                dr: int = -1
                while dr <= 1:
                    dc: int = -1
                    while dc <= 1:
                        if dr != 0 or dc != 0:
                            nb = nb + get_bit(rows, r + dr, c + dc)
                        dc = dc + 1
                    dr = dr + 1
                alive: int = get_bit(rows, r, c)
                if alive == 1:
                    if nb >= 4:
                        rmask = rmask | (1 << c)
                else:
                    if nb >= 5:
                        rmask = rmask | (1 << c)
                c = c + 1
            nxt[r] = rmask
            r = r + 1
        r = 0
        while r < 24:
            rows[r] = nxt[r]
            r = r + 1
        gen = gen + 1

    # Flood-fill open cavern cells to count connected rooms and largest room
    rooms: int = 0
    largest: int = 0
    open_cells: int = 0
    r = 1
    while r < 23:
        c = 1
        while c < 23:
            if get_bit(rows, r, c) == 0 and get_bit(vis, r, c) == 0:
                rooms = rooms + 1
                head: int = 0
                tail: int = 0
                vis[r] = vis[r] | (1 << c)
                queue[tail] = (r << 5) | c
                tail = tail + 1
                sz: int = 0
                while head < tail:
                    cur: int = queue[head]
                    head = head + 1
                    sz = sz + 1
                    cr: int = cur >> 5
                    cc: int = cur & 31
                    d: int = 0
                    while d < 4:
                        nr: int = cr
                        nc: int = cc
                        if d == 0:
                            nr = cr - 1
                        elif d == 1:
                            nr = cr + 1
                        elif d == 2:
                            nc = cc - 1
                        else:
                            nc = cc + 1
                        if nr > 0 and nr < 23 and nc > 0 and nc < 23:
                            if get_bit(rows, nr, nc) == 0 and get_bit(vis, nr, nc) == 0:
                                vis[nr] = vis[nr] | (1 << nc)
                                queue[tail] = (nr << 5) | nc
                                tail = tail + 1
                        d = d + 1
                open_cells = open_cells + sz
                if sz > largest:
                    largest = sz
            c = c + 1
        r = r + 1

    checksum: int = (rooms * 997 + largest * 31 + open_cells * 13) % 16777213
    r = 0
    while r < 24:
        checksum = (checksum * 17 + (rows[r] & 65535)) % 16777213
        r = r + 1
    return checksum
