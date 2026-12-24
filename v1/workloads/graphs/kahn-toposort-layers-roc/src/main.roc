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

perm : I32 -> I32
perm = |x| (x * 17 + 5) % 48

build_dag : I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
build_dag = |u_ord, n, adj, deg, indeg| if u_ord >= n {
    (adj, deg, indeg)
} else {
    u = perm(u_ord)
    v1_ord = u_ord + 1 + (u_ord % 3)
    v2_ord = u_ord + 2 + ((u_ord * 5) % 6)
    v3_ord = u_ord + 4 + ((u_ord * 7) % 9)
    (a1, d1, i1) = add_edge(u, v1_ord, adj, deg, indeg)
    (a2, d2, i2) = add_edge(u, v2_ord, a1, d1, i1)
    (a3, d3, i3) = add_edge(u, v3_ord, a2, d2, i2)
    build_dag(u_ord + 1, n, a3, d3, i3)
}

add_edge : I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
add_edge = |u, v_ord, adj, deg, indeg| if v_ord >= 48 {
    (adj, deg, indeg)
} else {
    v = perm(v_ord)
    du = get_at(deg, to_u64(u))
    adj2 = set_at(adj, to_u64(u * 3 + du), v)
    deg2 = set_at(deg, to_u64(u), du + 1)
    ind2 = set_at(indeg, to_u64(v), get_at(indeg, to_u64(v)) + 1)
    (adj2, deg2, ind2)
}

seed_queue : I32, I32, List(I32), List(I32), I32 -> (List(I32), I32)
seed_queue = |i, n, indeg, q, qt| if i >= n {
    (q, qt)
} else if get_at(indeg, to_u64(i)) == 0 {
    seed_queue(i + 1, n, indeg, set_at(q, to_u64(qt), i), qt + 1)
} else {
    seed_queue(i + 1, n, indeg, q, qt)
}

relax_out : I32, I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32 -> (List(I32), List(I32), List(I32), I32)
relax_out = |k, du, u, lu, adj, indeg, layer, q, qt| if k >= du {
    (indeg, layer, q, qt)
} else {
    v = get_at(adj, to_u64(u * 3 + k))
    uv = to_u64(v)
    lv = get_at(layer, uv)
    layer2 = if lu + 1 > lv { set_at(layer, uv, lu + 1) } else { layer }
    ind_v = get_at(indeg, uv) - 1
    indeg2 = set_at(indeg, uv, ind_v)
    (q2, qt2) = if ind_v == 0 { (set_at(q, to_u64(qt), v), qt + 1) } else { (q, qt) }
    relax_out(k + 1, du, u, lu, adj, indeg2, layer2, q2, qt2)
}

kahn_bfs : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), I32, I32 -> I32
kahn_bfs = |qh, qt, adj, deg, indeg, layer, q, max_l, acc| if qh >= qt {
    (acc + max_l * 313 + qt * 17) % mod_val
} else {
    u = get_at(q, to_u64(qh))
    lu = get_at(layer, to_u64(u))
    ml2 = if lu > max_l { lu } else { max_l }
    (ind2, lay2, q2, qt2) = relax_out(0, get_at(deg, to_u64(u)), u, lu, adj, indeg, layer, q, qt)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 23 + I32.to_i64(u * 7 + lu)) % I32.to_i64(mod_val))
    kahn_bfs(qh + 1, qt2, adj, deg, ind2, lay2, q2, ml2, acc2)
}

main! = || {
    adj0 = init_zeros(0, 144, List.with_capacity(144))
    deg0 = init_zeros(0, 48, List.with_capacity(48))
    ind0 = init_zeros(0, 48, List.with_capacity(48))
    (adj, deg, indeg) = build_dag(0, 48, adj0, deg0, ind0)
    q0 = init_zeros(0, 48, List.with_capacity(48))
    (q1, qt) = seed_queue(0, 48, indeg, q0, 0)
    layer = init_zeros(0, 48, List.with_capacity(48))
    kahn_bfs(0, qt, adj, deg, indeg, layer, q1, 0, 19)
}
