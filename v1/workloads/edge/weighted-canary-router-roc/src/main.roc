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

build_weights : I32, I32, List(I32) -> List(I32)
build_weights = |i, n, acc| if i >= n {
    acc
} else {
    w = 15 + ((i * 29 + 7) % 105)
    build_weights(i + 1, n, List.append(acc, w))
}

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

rendezvous_score : I32, I32, I32 -> I64
rendezvous_score = |req_hash, pool, weight| {
    r = I32.to_i64(req_hash % 1000003)
    mixed = (r * 2654435761 + I32.to_i64(pool + 1) * 1013904223) % 1000003
    pos = if mixed < 0 { -mixed } else { mixed }
    pos * I32.to_i64(weight)
}

pick_pool : I32, I32, I32, List(I32), I32, I64 -> I32
pick_pool = |p, n, req_hash, weights, best_p, best_s| if p >= n {
    best_p
} else {
    w = get_at(weights, to_u64(p))
    sc = rendezvous_score(req_hash, p, w)
    if sc > best_s {
        pick_pool(p + 1, n, req_hash, weights, p, sc)
    } else {
        pick_pool(p + 1, n, req_hash, weights, best_p, best_s)
    }
}

route_all : I32, I32, List(I32), List(I32), I32 -> (List(I32), I32)
route_all = |i, n, weights, counts, acc| if i >= n {
    (counts, acc)
} else {
    req_h = I64.to_i32_wrap(((I32.to_i64(i) * 48271 + 31337) % 2147483647))
    chosen = pick_pool(0, 12, req_h, weights, 0, -1)
    u = to_u64(chosen)
    c = get_at(counts, u)
    counts2 = set_at(counts, u, c + 1)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 31 + I32.to_i64(chosen + 1)) % I32.to_i64(mod_val))
    route_all(i + 1, n, weights, counts2, acc2)
}

sum_weighted : I32, I32, List(I32), I32 -> I32
sum_weighted = |i, n, counts, acc| if i >= n {
    acc
} else {
    c = get_at(counts, to_u64(i))
    sum_weighted(i + 1, n, counts, (acc + c * (i * 17 + 5)) % mod_val)
}

main! = || {
    weights = build_weights(0, 12, List.with_capacity(12))
    counts = init_zeros(0, 12, List.with_capacity(12))
    (counts2, acc) = route_all(0, 350, weights, counts, 41)
    (acc + sum_weighted(0, 12, counts2, 0)) % mod_val
}
