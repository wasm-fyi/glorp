app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

pow2 : I32 -> I32
pow2 = |k|
    if k == 0 { 1 }
    else if k == 1 { 2 }
    else if k == 2 { 4 }
    else if k == 3 { 8 }
    else if k == 4 { 16 }
    else if k == 5 { 32 }
    else if k == 6 { 64 }
    else if k == 7 { 128 }
    else if k == 8 { 256 }
    else { 512 }

popcount9 : I32, I32 -> I32
popcount9 = |m, acc|
    if m == 0 { acc } else { popcount9(m.bitwise_and(m - 1), acc + 1) }

# Build initial row/col/box 9-bit masks (bit d-1 set means digit d is used)
init_masks : List(I32), I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
init_masks = |board, idx, rows, cols, boxes|
    if idx >= 81 {
        (rows, cols, boxes)
    } else {
        d = get_i(board, idx.to_u64_wrap())
        if d == 0 {
            init_masks(board, idx + 1, rows, cols, boxes)
        } else {
            r = (idx // 9).to_u64_wrap()
            c = (idx % 9).to_u64_wrap()
            b = ((idx // 27) * 3 + (idx % 9) // 3).to_u64_wrap()
            bit = pow2(d - 1)
            r2 = set_i(rows, r, get_i(rows, r).bitwise_or(bit))
            c2 = set_i(cols, c, get_i(cols, c).bitwise_or(bit))
            b2 = set_i(boxes, b, get_i(boxes, b).bitwise_or(bit))
            init_masks(board, idx + 1, r2, c2, b2)
        }
    }

# Minimum Remaining Values (MRV): find empty cell with fewest candidate bits
find_mrv : List(I32), List(I32), List(I32), List(I32), I32, I32, I32, I32 -> (I32, I32)
find_mrv = |board, rows, cols, boxes, idx, best_idx, best_cnt, best_cands|
    if idx >= 81 {
        (best_idx, best_cands)
    } else if get_i(board, idx.to_u64_wrap()) != 0 {
        find_mrv(board, rows, cols, boxes, idx + 1, best_idx, best_cnt, best_cands)
    } else {
        r = (idx // 9).to_u64_wrap()
        c = (idx % 9).to_u64_wrap()
        b = ((idx // 27) * 3 + (idx % 9) // 3).to_u64_wrap()
        used = get_i(rows, r).bitwise_or(get_i(cols, c)).bitwise_or(get_i(boxes, b))
        cands = 511 - used
        cnt = popcount9(cands, 0)
        if cnt < best_cnt {
            find_mrv(board, rows, cols, boxes, idx + 1, idx, cnt, cands)
        } else {
            find_mrv(board, rows, cols, boxes, idx + 1, best_idx, best_cnt, best_cands)
        }
    }

try_digits : List(I32), List(I32), List(I32), List(I32), I32, I32, I32 -> (Bool, List(I32))
try_digits = |board, rows, cols, boxes, idx, d, cands|
    if d > 9 {
        (Bool.False, board)
    } else {
        bit = pow2(d - 1)
        if cands.bitwise_and(bit) == 0 {
            try_digits(board, rows, cols, boxes, idx, d + 1, cands)
        } else {
            r = (idx // 9).to_u64_wrap()
            c = (idx % 9).to_u64_wrap()
            b = ((idx // 27) * 3 + (idx % 9) // 3).to_u64_wrap()
            b_next = set_i(board, idx.to_u64_wrap(), d)
            r_next = set_i(rows, r, get_i(rows, r).bitwise_or(bit))
            c_next = set_i(cols, c, get_i(cols, c).bitwise_or(bit))
            x_next = set_i(boxes, b, get_i(boxes, b).bitwise_or(bit))
            (ok, sol) = solve_sudoku(b_next, r_next, c_next, x_next)
            if ok {
                (Bool.True, sol)
            } else {
                try_digits(board, rows, cols, boxes, idx, d + 1, cands)
            }
        }
    }

solve_sudoku : List(I32), List(I32), List(I32), List(I32) -> (Bool, List(I32))
solve_sudoku = |board, rows, cols, boxes| {
    (idx, cands) = find_mrv(board, rows, cols, boxes, 0, -1, 10, 0)
    if idx < 0 {
        (Bool.True, board)
    } else if cands == 0 {
        (Bool.False, board)
    } else {
        try_digits(board, rows, cols, boxes, idx, 1, cands)
    }
}

hash_board : List(I32), I32, I32 -> I32
hash_board = |board, i, acc|
    if i >= 81 { acc } else { hash_board(board, i + 1, norm_mod(acc * 31 + get_i(board, i.to_u64_wrap()))) }

main! = || {
    # Classic deterministic 9x9 Sudoku puzzle
    p1 = [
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
    z9 = [0, 0, 0, 0, 0, 0, 0, 0, 0]
    (r1, c1, b1) = init_masks(p1, 0, z9, z9, z9)
    (_ok1, s1) = solve_sudoku(p1, r1, c1, b1)

    p2 = [
        0, 0, 0, 2, 6, 0, 7, 0, 1,
        6, 8, 0, 0, 7, 0, 0, 9, 0,
        1, 9, 0, 0, 0, 4, 5, 0, 0,
        8, 2, 0, 1, 0, 0, 0, 4, 0,
        0, 0, 4, 6, 0, 2, 9, 0, 0,
        0, 5, 0, 0, 0, 3, 0, 2, 8,
        0, 0, 9, 3, 0, 0, 0, 7, 4,
        0, 4, 0, 0, 5, 0, 0, 3, 6,
        7, 0, 3, 0, 1, 8, 0, 0, 0,
    ]
    (r2, c2, b2) = init_masks(p2, 0, z9, z9, z9)
    (_ok2, s2) = solve_sudoku(p2, r2, c2, b2)
    hash_board(s2, 0, hash_board(s1, 0, 97))
}
