def eval_window(c0: int, c1: int, c2: int, c3: int, player: int) -> int:
    mine: int = 0
    opp: int = 0
    if c0 == player:
        mine = mine + 1
    elif c0 != 0:
        opp = opp + 1
    if c1 == player:
        mine = mine + 1
    elif c1 != 0:
        opp = opp + 1
    if c2 == player:
        mine = mine + 1
    elif c2 != 0:
        opp = opp + 1
    if c3 == player:
        mine = mine + 1
    elif c3 != 0:
        opp = opp + 1

    if mine == 4:
        return 1000
    if opp == 4:
        return -1000
    if mine == 3 and opp == 0:
        return 12
    if mine == 2 and opp == 0:
        return 3
    if opp == 3 and mine == 0:
        return -14
    if opp == 2 and mine == 0:
        return -3
    return 0


def eval_board(board: list[int], player: int) -> int:
    score: int = 0
    # Center-column preference
    r: int = 0
    while r < 6:
        cell: int = board[r * 7 + 3]
        if cell == player:
            score = score + 4
        elif cell != 0:
            score = score - 4
        r = r + 1

    # Horizontal windows
    r = 0
    while r < 6:
        c: int = 0
        while c < 4:
            b: int = r * 7 + c
            score = score + eval_window(board[b], board[b + 1], board[b + 2], board[b + 3], player)
            c = c + 1
        r = r + 1

    # Vertical windows
    r = 0
    while r < 3:
        c = 0
        while c < 7:
            b = r * 7 + c
            score = score + eval_window(board[b], board[b + 7], board[b + 14], board[b + 21], player)
            c = c + 1
        r = r + 1

    # Diagonal windows
    r = 0
    while r < 3:
        c = 0
        while c < 4:
            b = r * 7 + c
            score = score + eval_window(board[b], board[b + 8], board[b + 16], board[b + 24], player)
            b2: int = r * 7 + (c + 3)
            score = score + eval_window(board[b2], board[b2 + 6], board[b2 + 12], board[b2 + 18], player)
            c = c + 1
        r = r + 1
    return score


def alphabeta(
    board: list[int],
    heights: list[int],
    depth: int,
    alpha: int,
    beta: int,
    player: int,
    order: list[int],
) -> int:
    val: int = eval_board(board, player)
    if depth == 0 or val >= 500 or val <= -500:
        return val

    best: int = -100000
    opp: int = 3 - player
    i: int = 0
    while i < 7:
        col: int = order[i]
        h: int = heights[col]
        if h < 6:
            board[h * 7 + col] = player
            heights[col] = h + 1
            sc: int = -alphabeta(board, heights, depth - 1, -beta, -alpha, opp, order)
            heights[col] = h
            board[h * 7 + col] = 0
            if sc > best:
                best = sc
            if sc > alpha:
                alpha = sc
            if alpha >= beta:
                break
        i = i + 1
    if best == -100000:
        return 0
    return best


def benchmark() -> int:
    board: list[int] = [0] * 42
    heights: list[int] = [0] * 7
    order: list[int] = [3, 2, 4, 1, 5, 0, 6]

    rng: int = 192837
    checksum: int = 0
    game: int = 0
    while game < 6:
        i: int = 0
        while i < 42:
            board[i] = 0
            i = i + 1
        i = 0
        while i < 7:
            heights[i] = 0
            i = i + 1

        # Seed 8 opening plies deterministically
        ply: int = 0
        while ply < 8:
            rng = (rng * 1597 + 51749) & 1048575
            col: int = (rng >> 10) % 7
            if heights[col] < 6:
                board[heights[col] * 7 + col] = 1 if (ply & 1) == 0 else 2
                heights[col] = heights[col] + 1
            ply = ply + 1

        sc: int = alphabeta(board, heights, 3, -100000, 100000, 1, order)
        adj: int = sc + 50000
        checksum = (checksum * 31 + adj) % 16777213
        game = game + 1

    return checksum
