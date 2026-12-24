app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

inf : I32
inf = 999999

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

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { -x } else { x }

init_list : I32, I32, I32, List(I32) -> List(I32)
init_list = |i, n, val, acc| if i >= n { acc } else { init_list(i + 1, n, val, List.append(acc, val)) }

build_grid : I32, I32, I32, List(I32) -> List(I32)
build_grid = |idx, n, seed, acc| if idx >= n {
    acc
} else {
    y = idx // 16
    x = idx % 16
    is_corridor = x == 1 or y == 1 or x == 14 or y == 14 or (x == 8 and y != 5) or (y == 8 and x != 11)
    h = (idx * 73 + seed * 31) % 100
    wall = if is_corridor { 0 } else if h < 34 { 1 } else { 0 }
    build_grid(idx + 1, n, seed, List.append(acc, wall))
}

pick_best : I32, I32, I32, I32, List(I32), List(I32), I32, I32 -> I32
pick_best = |i, n, gx, gy, gscore, closed, best_idx, best_f| if i >= n {
    best_idx
} else {
    u = to_u64(i)
    if get_at(closed, u) == 1 {
        pick_best(i + 1, n, gx, gy, gscore, closed, best_idx, best_f)
    } else {
        g = get_at(gscore, u)
        if g >= inf {
            pick_best(i + 1, n, gx, gy, gscore, closed, best_idx, best_f)
        } else {
            f = g + abs_i32((i % 16) - gx) + abs_i32((i // 16) - gy)
            if f < best_f {
                pick_best(i + 1, n, gx, gy, gscore, closed, i, f)
            } else {
                pick_best(i + 1, n, gx, gy, gscore, closed, best_idx, best_f)
            }
        }
    }
}

relax_nb : I32, I32, I32, List(I32), List(I32), List(I32) -> List(I32)
relax_nb = |nx, ny, ng, grid, closed, gscore| if nx < 0 or nx >= 16 or ny < 0 or ny >= 16 {
    gscore
} else {
    ni = ny * 16 + nx
    u = to_u64(ni)
    if get_at(grid, u) == 1 or get_at(closed, u) == 1 {
        gscore
    } else if ng < get_at(gscore, u) {
        set_at(gscore, u, ng)
    } else {
        gscore
    }
}

astar_loop : I32, I32, I32, I32, List(I32), List(I32), List(I32), I32 -> (I32, I32)
astar_loop = |steps, goal, gx, gy, grid, gscore, closed, expanded| if steps >= 256 {
    (get_at(gscore, to_u64(goal)), expanded)
} else {
    cur = pick_best(0, 256, gx, gy, gscore, closed, -1, inf)
    if cur < 0 or cur == goal {
        (get_at(gscore, to_u64(goal)), expanded)
    } else {
        closed2 = set_at(closed, to_u64(cur), 1)
        g_cur = get_at(gscore, to_u64(cur))
        cx = cur % 16
        cy = cur // 16
        g1 = relax_nb(cx + 1, cy, g_cur + 1, grid, closed2, gscore)
        g2 = relax_nb(cx - 1, cy, g_cur + 1, grid, closed2, g1)
        g3 = relax_nb(cx, cy + 1, g_cur + 1, grid, closed2, g2)
        g4 = relax_nb(cx, cy - 1, g_cur + 1, grid, closed2, g3)
        astar_loop(steps + 1, goal, gx, gy, grid, g4, closed2, expanded + 1)
    }
}

run_queries : I32, I32, I32 -> I32
run_queries = |q, nq, acc| if q >= nq {
    acc
} else {
    grid = build_grid(0, 256, q + 1, List.with_capacity(256))
    sx = if (q % 2) == 0 { 1 } else { 14 }
    sy = 1
    gx = if (q % 2) == 0 { 14 } else { 1 }
    gy = 14
    gscore = set_at(init_list(0, 256, inf, List.with_capacity(256)), to_u64(sy * 16 + sx), 0)
    closed = init_list(0, 256, 0, List.with_capacity(256))
    (dist, exp) = astar_loop(0, gy * 16 + gx, gx, gy, grid, gscore, closed, 0)
    run_queries(q + 1, nq, (acc * 37 + dist * 19 + exp) % mod_val)
}

main! = || {
    run_queries(0, 4, 23)
}
