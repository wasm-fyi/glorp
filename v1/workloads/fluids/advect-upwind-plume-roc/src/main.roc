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

init_plume : I32, I32, List(I32) -> List(I32)
init_plume = |idx, n, acc| if idx >= n {
    acc
} else {
    y = idx // 24
    x = idx % 24
    dx = x - 6
    dy = y - 6
    d2 = dx * dx + dy * dy
    c = if d2 < 25 { (25 - d2) * 400 } else { 0 }
    init_plume(idx + 1, n, List.append(acc, c))
}

advect_step : I32, I32, List(I32), List(I32) -> List(I32)
advect_step = |y, x, src, dst| if y >= 23 {
    dst
} else if x >= 23 {
    advect_step(y + 1, 1, src, dst)
} else {
    idx = y * 24 + x
    c = get_at(src, to_u64(idx))
    ux = 180 + (y * 8) - (x * 4)
    vy = 140 + (x * 6) - (y * 5)
    dcx = if ux >= 0 {
        c - get_at(src, to_u64(idx - 1))
    } else {
        get_at(src, to_u64(idx + 1)) - c
    }
    dcy = if vy >= 0 {
        c - get_at(src, to_u64(idx - 24))
    } else {
        get_at(src, to_u64(idx + 24)) - c
    }
    c_next = c - ((ux * dcx + vy * dcy) // 1000)
    clamped = if c_next < 0 { 0 } else if c_next > 20000 { 20000 } else { c_next }
    advect_step(y, x + 1, src, set_at(dst, to_u64(idx), clamped))
}

run_advect : I32, I32, List(I32), List(I32) -> List(I32)
run_advect = |t, nt, g1, g2| if t >= nt {
    g1
} else {
    g2_next = advect_step(1, 1, g1, g2)
    run_advect(t + 1, nt, g2_next, g1)
}

digest : U64, U64, List(I32), I32 -> I32
digest = |i, n, g, acc| if i >= n {
    acc
} else {
    digest(i + 1, n, g, I64.to_i32_wrap((I32.to_i64(acc) * 17 + I32.to_i64(get_at(g, i))) % I32.to_i64(mod_val)))
}

main! = || {
    g1 = init_plume(0, 576, List.with_capacity(576))
    g2 = init_plume(0, 576, List.with_capacity(576))
    final_g = run_advect(0, 20, g1, g2)
    digest(0, 576, final_g, 29)
}
