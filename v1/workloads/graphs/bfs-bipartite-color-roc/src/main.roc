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

init_list : I32, I32, I32, List(I32) -> List(I32)
init_list = |i, n, val, acc| if i >= n { acc } else { init_list(i + 1, n, val, List.append(acc, val)) }

build_adj : I32, I32, I32, List(I32) -> List(I32)
build_adj = |i, n, odd_edge, acc| if i >= n {
    acc
} else {
    u = i // 4
    k = i % 4
    v = if k == 0 {
        (u + 1) % 48
    } else if k == 1 {
        (u + 47) % 48
    } else if k == 2 {
        (u + 7) % 48
    } else if odd_edge == 1 and u == 10 {
        12
    } else {
        (u + 41) % 48
    }
    build_adj(i + 1, n, odd_edge, List.append(acc, v))
}

bfs_nbs : I32, I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), List(I32), I32, I32)
bfs_nbs = |k, u, cu, du, adj, color, dist, q, qt, conflicts| if k >= 4 {
    (color, dist, q, qt, conflicts)
} else {
    v = get_at(adj, to_u64(u * 4 + k))
    uv = to_u64(v)
    cv = get_at(color, uv)
    if cv == 0 {
        nc = if cu == 1 { 2 } else { 1 }
        bfs_nbs(k + 1, u, cu, du, adj, set_at(color, uv, nc), set_at(dist, uv, du + 1), set_at(q, to_u64(qt), v), qt + 1, conflicts)
    } else {
        c2 = if cv == cu { conflicts + 1 } else { conflicts }
        bfs_nbs(k + 1, u, cu, du, adj, color, dist, q, qt, c2)
    }
}

bfs_loop : I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), I32, I32)
bfs_loop = |qh, qt, adj, color, dist, q, max_d, conflicts| if qh >= qt {
    (color, dist, max_d, conflicts)
} else {
    u = get_at(q, to_u64(qh))
    cu = get_at(color, to_u64(u))
    du = get_at(dist, to_u64(u))
    md2 = if du > max_d { du } else { max_d }
    (col2, dist2, q2, qt2, conf2) = bfs_nbs(0, u, cu, du, adj, color, dist, q, qt, conflicts)
    bfs_loop(qh + 1, qt2, adj, col2, dist2, q2, md2, conf2)
}

run_sources : I32, I32, I32 -> I32
run_sources = |s, ns, acc| if s >= ns {
    acc
} else {
    odd = s % 2
    src = (s * 11) % 48
    adj = build_adj(0, 192, odd, List.with_capacity(192))
    color = set_at(init_list(0, 48, 0, List.with_capacity(48)), to_u64(src), 1)
    dist = set_at(init_list(0, 48, -1, List.with_capacity(48)), to_u64(src), 0)
    q = set_at(init_list(0, 48, 0, List.with_capacity(48)), 0, src)
    (col2, dist2, max_d, conf) = bfs_loop(0, 1, adj, color, dist, q, 0, 0)
    bip = if conf == 0 { 1 } else { 0 }
    dsum = sum_dist(0, 48, dist2, col2, 0)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 31 + I32.to_i64(bip * 1009 + max_d * 17 + conf * 7 + dsum)) % I32.to_i64(mod_val))
    run_sources(s + 1, ns, acc2)
}

sum_dist : I32, I32, List(I32), List(I32), I32 -> I32
sum_dist = |i, n, dist, col, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    sum_dist(i + 1, n, dist, col, (acc + get_at(dist, u) * 3 + get_at(col, u)) % mod_val)
}

main! = || {
    run_sources(0, 6, 23)
}
