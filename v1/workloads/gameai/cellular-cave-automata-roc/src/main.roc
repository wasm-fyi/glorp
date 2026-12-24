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

init_map : I32, I32, List(I32) -> List(I32)
init_map = |idx, n, acc| if idx >= n {
    acc
} else {
    y = idx // 20
    x = idx % 20
    wall = if x == 0 or y == 0 or x == 19 or y == 19 {
        1
    } else if ((idx * 73 + y * 19 + x * 41) % 100) < 46 {
        1
    } else {
        0
    }
    init_map(idx + 1, n, List.append(acc, wall))
}

count_nb : I32, I32, List(I32) -> I32
count_nb = |x, y, g| {
    i = y * 20 + x
    get_at(g, to_u64(i - 21)) + get_at(g, to_u64(i - 20)) + get_at(g, to_u64(i - 19))
    + get_at(g, to_u64(i - 1)) + get_at(g, to_u64(i + 1))
    + get_at(g, to_u64(i + 19)) + get_at(g, to_u64(i + 20)) + get_at(g, to_u64(i + 21))
}

smooth_step : I32, I32, List(I32), List(I32) -> List(I32)
smooth_step = |y, x, src, dst| if y >= 19 {
    dst
} else if x >= 19 {
    smooth_step(y + 1, 1, src, dst)
} else {
    idx = y * 20 + x
    cur = get_at(src, to_u64(idx))
    nb = count_nb(x, y, src)
    nxt = if cur == 1 {
        if nb >= 4 { 1 } else { 0 }
    } else {
        if nb >= 5 { 1 } else { 0 }
    }
    smooth_step(y, x + 1, src, set_at(dst, to_u64(idx), nxt))
}

run_smooth : I32, I32, List(I32), List(I32) -> List(I32)
run_smooth = |iter, limit, g1, g2| if iter >= limit {
    g1
} else {
    g2_next = smooth_step(1, 1, g1, g2)
    run_smooth(iter + 1, limit, g2_next, g1)
}

flood_push : I32, I32, List(I32), List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
flood_push = |nx, ny, grid, vis, stack, sp| if nx < 0 or nx >= 20 or ny < 0 or ny >= 20 {
    (vis, stack, sp)
} else {
    ni = ny * 20 + nx
    u = to_u64(ni)
    if get_at(grid, u) == 0 and get_at(vis, u) == 0 {
        (set_at(vis, u, 1), set_at(stack, to_u64(sp), ni), sp + 1)
    } else {
        (vis, stack, sp)
    }
}

flood_pop : List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), I32)
flood_pop = |grid, vis, stack, sp, sz| if sp <= 0 {
    (vis, stack, sz)
} else {
    cur = get_at(stack, to_u64(sp - 1))
    cx = cur % 20
    cy = cur // 20
    (v1, s1, p1) = flood_push(cx + 1, cy, grid, vis, stack, sp - 1)
    (v2, s2, p2) = flood_push(cx - 1, cy, grid, v1, s1, p1)
    (v3, s3, p3) = flood_push(cx, cy + 1, grid, v2, s2, p2)
    (v4, s4, p4) = flood_push(cx, cy - 1, grid, v3, s3, p3)
    flood_pop(grid, v4, s4, p4, sz + 1)
}

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

count_rooms : I32, I32, List(I32), List(I32), List(I32), I32, I32, I32 -> I32
count_rooms = |i, n, grid, vis, stack, rooms, max_sz, acc| if i >= n {
    (acc + rooms * 313 + max_sz * 17) % mod_val
} else {
    u = to_u64(i)
    if get_at(grid, u) == 0 and get_at(vis, u) == 0 {
        vis1 = set_at(vis, u, 1)
        st1 = set_at(stack, 0, i)
        (vis2, st2, sz) = flood_pop(grid, vis1, st1, 1, 0)
        ms = if sz > max_sz { sz } else { max_sz }
        count_rooms(i + 1, n, grid, vis2, st2, rooms + 1, ms, (acc * 19 + sz) % mod_val)
    } else {
        count_rooms(i + 1, n, grid, vis, stack, rooms, max_sz, acc)
    }
}

main! = || {
    g1 = init_map(0, 400, List.with_capacity(400))
    g2 = init_map(0, 400, List.with_capacity(400))
    cave = run_smooth(0, 5, g1, g2)
    vis = init_zeros(0, 400, List.with_capacity(400))
    stack = init_zeros(0, 400, List.with_capacity(400))
    count_rooms(0, 400, cave, vis, stack, 0, 0, 29)
}
