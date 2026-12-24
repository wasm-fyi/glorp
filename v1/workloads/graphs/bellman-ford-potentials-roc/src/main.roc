app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

inf : I32
inf = 1000000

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

init_dist : I32, I32, List(I32) -> List(I32)
init_dist = |i, n, acc| if i >= n { acc } else { init_dist(i + 1, n, List.append(acc, if i == 0 { 0 } else { inf })) }

build_edges : I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
build_edges = |i, m, us, vs, ws| if i >= m {
    (us, vs, ws)
} else {
    u = i % 32
    step = 1 + ((i // 32) * 3 + (i % 5))
    v = (u + step) % 32
    w = if v > u {
        ((i * 19 + 7) % 45) - 8
    } else {
        25 + ((i * 13) % 35)
    }
    build_edges(i + 1, m, List.append(us, u), List.append(vs, v), List.append(ws, w))
}

relax_pass : I32, I32, List(I32), List(I32), List(I32), List(I32), I32 -> (List(I32), I32)
relax_pass = |e, m, us, vs, ws, dist, changed| if e >= m {
    (dist, changed)
} else {
    ue = to_u64(e)
    u = get_at(us, ue)
    v = get_at(vs, ue)
    w = get_at(ws, ue)
    du = get_at(dist, to_u64(u))
    if du < inf and du + w < get_at(dist, to_u64(v)) {
        relax_pass(e + 1, m, us, vs, ws, set_at(dist, to_u64(v), du + w), 1)
    } else {
        relax_pass(e + 1, m, us, vs, ws, dist, changed)
    }
}

run_bf : I32, I32, List(I32), List(I32), List(I32), List(I32) -> List(I32)
run_bf = |iter, limit, us, vs, ws, dist| if iter >= limit {
    dist
} else {
    (dist2, changed) = relax_pass(0, 112, us, vs, ws, dist, 0)
    if changed == 0 { dist2 } else { run_bf(iter + 1, limit, us, vs, ws, dist2) }
}

digest : I32, I32, List(I32), I32 -> I32
digest = |i, n, dist, acc| if i >= n {
    acc
} else {
    d = get_at(dist, to_u64(i))
    v = (d + 50000) % 100000
    digest(i + 1, n, dist, I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    (us, vs, ws) = build_edges(0, 112, List.with_capacity(112), List.with_capacity(112), List.with_capacity(112))
    dist0 = init_dist(0, 32, List.with_capacity(32))
    dist1 = run_bf(0, 31, us, vs, ws, dist0)
    (_, neg_cycle) = relax_pass(0, 112, us, vs, ws, dist1, 0)
    (digest(0, 32, dist1, 29) + neg_cycle * 997) % mod_val
}
