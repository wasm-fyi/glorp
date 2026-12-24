app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

set_at : List(I32), U64, I32 -> List(I32)
set_at = |xs, idx, val| match List.set(xs, idx, val) {
    Ok(ys) => ys
    Err(_) => xs
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

score_window : I32, I32, I32, I32 -> I32
score_window = |a, b, c, d| {
    p1 = (if a == 1 { 1 } else { 0 }) + (if b == 1 { 1 } else { 0 }) + (if c == 1 { 1 } else { 0 }) + (if d == 1 { 1 } else { 0 })
    p2 = (if a == 2 { 1 } else { 0 }) + (if b == 2 { 1 } else { 0 }) + (if c == 2 { 1 } else { 0 }) + (if d == 2 { 1 } else { 0 })
    if p1 == 4 { 10000 }
    else if p2 == 4 { -10000 }
    else if p1 == 3 and p2 == 0 { 45 }
    else if p2 == 3 and p1 == 0 { -50 }
    else if p1 == 2 and p2 == 0 { 8 }
    else if p2 == 2 and p1 == 0 { -9 }
    else { 0 }
}

eval_horiz : I32, I32, List(I32), I32 -> I32
eval_horiz = |r, c, b, acc| if r >= 6 {
    acc
} else if c >= 4 {
    eval_horiz(r + 1, 0, b, acc)
} else {
    i = r * 7 + c
    s = score_window(get_at(b, to_u64(i)), get_at(b, to_u64(i + 1)), get_at(b, to_u64(i + 2)), get_at(b, to_u64(i + 3)))
    eval_horiz(r, c + 1, b, acc + s)
}

eval_vert : I32, I32, List(I32), I32 -> I32
eval_vert = |r, c, b, acc| if r >= 3 {
    acc
} else if c >= 7 {
    eval_vert(r + 1, 0, b, acc)
} else {
    i = r * 7 + c
    s = score_window(get_at(b, to_u64(i)), get_at(b, to_u64(i + 7)), get_at(b, to_u64(i + 14)), get_at(b, to_u64(i + 21)))
    eval_vert(r, c + 1, b, acc + s)
}

eval_center : I32, List(I32), I32 -> I32
eval_center = |r, b, acc| if r >= 6 {
    acc
} else {
    v = get_at(b, to_u64(r * 7 + 3))
    d = if v == 1 { 6 } else if v == 2 { -6 } else { 0 }
    eval_center(r + 1, b, acc + d)
}

eval_board : List(I32) -> I32
eval_board = |b| eval_horiz(0, 0, b, 0) + eval_vert(0, 0, b, 0) + eval_center(0, b, 0)

alphabeta : List(I32), List(I32), I32, I32, I32, I32 -> I32
alphabeta = |board, heights, depth, alpha, beta, player| {
    sc = eval_board(board)
    if depth == 0 or sc > 5000 or sc < -5000 {
        sc
    } else if player == 1 {
        ab_max(0, board, heights, depth, alpha, beta, -99999)
    } else {
        ab_min(0, board, heights, depth, alpha, beta, 99999)
    }
}

col_order : I32 -> I32
col_order = |k| if k == 0 { 3 } else if k == 1 { 2 } else if k == 2 { 4 } else if k == 3 { 1 } else if k == 4 { 5 } else if k == 5 { 0 } else { 6 }

ab_max : I32, List(I32), List(I32), I32, I32, I32, I32 -> I32
ab_max = |k, board, heights, depth, alpha, beta, best| if k >= 7 {
    best
} else {
    c = col_order(k)
    h = get_at(heights, to_u64(c))
    if h >= 6 {
        ab_max(k + 1, board, heights, depth, alpha, beta, best)
    } else {
        b2 = set_at(board, to_u64(h * 7 + c), 1)
        h2 = set_at(heights, to_u64(c), h + 1)
        val = alphabeta(b2, h2, depth - 1, alpha, beta, 2)
        best2 = if val > best { val } else { best }
        alpha2 = if best2 > alpha { best2 } else { alpha }
        if alpha2 >= beta {
            best2
        } else {
            ab_max(k + 1, board, heights, depth, alpha2, beta, best2)
        }
    }
}

ab_min : I32, List(I32), List(I32), I32, I32, I32, I32 -> I32
ab_min = |k, board, heights, depth, alpha, beta, best| if k >= 7 {
    best
} else {
    c = col_order(k)
    h = get_at(heights, to_u64(c))
    if h >= 6 {
        ab_min(k + 1, board, heights, depth, alpha, beta, best)
    } else {
        b2 = set_at(board, to_u64(h * 7 + c), 2)
        h2 = set_at(heights, to_u64(c), h + 1)
        val = alphabeta(b2, h2, depth - 1, alpha, beta, 1)
        best2 = if val < best { val } else { best }
        beta2 = if best2 < beta { best2 } else { beta }
        if alpha >= beta2 {
            best2
        } else {
            ab_min(k + 1, board, heights, depth, alpha, beta2, best2)
        }
    }
}

seed_moves : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
seed_moves = |m, nm, offset, board, heights| if m >= nm {
    (board, heights)
} else {
    c = (m * 3 + offset) % 7
    h = get_at(heights, to_u64(c))
    p = (m % 2) + 1
    seed_moves(m + 1, nm, offset, set_at(board, to_u64(h * 7 + c), p), set_at(heights, to_u64(c), h + 1))
}

run_positions : I32, I32, I32 -> I32
run_positions = |p, np, acc| if p >= np {
    acc
} else {
    b0 = init_zeros(0, 42, List.with_capacity(42))
    h0 = init_zeros(0, 7, List.with_capacity(7))
    (b1, h1) = seed_moves(0, 6 + p, p * 2, b0, h0)
    sc = alphabeta(b1, h1, 3, -99999, 99999, 1)
    pos = (sc + 50000) % mod_val
    run_positions(p + 1, np, (acc * 31 + pos) % mod_val)
}

main! = || {
    run_positions(0, 4, 17)
}
