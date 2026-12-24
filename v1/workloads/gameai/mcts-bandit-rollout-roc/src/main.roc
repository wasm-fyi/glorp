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

isqrt_loop : I32, I32 -> I32
isqrt_loop = |n, x| {
    nx = (x + n // x) // 2
    if nx >= x { x } else { isqrt_loop(n, nx) }
}

isqrt : I32 -> I32
isqrt = |n| if n <= 1 { n } else { isqrt_loop(n, n // 2 + 1) }

ucb_score : I32, I32, List(I32), List(I32) -> I32
ucb_score = |child, parent_v, visits, rewards| {
    u = to_u64(child)
    cv = get_at(visits, u)
    if cv == 0 {
        1000000
    } else {
        mean = (get_at(rewards, u) * 100) // cv
        expl = (140 * isqrt(parent_v * 16)) // isqrt(cv * 4)
        mean + expl
    }
}

best_child : I32, I32, I32, List(I32), List(I32), I32, I32 -> I32
best_child = |k, base, pv, visits, rewards, best_c, best_s| if k >= 4 {
    best_c
} else {
    c = base + k
    sc = ucb_score(c, pv, visits, rewards)
    if sc > best_s {
        best_child(k + 1, base, pv, visits, rewards, c, sc)
    } else {
        best_child(k + 1, base, pv, visits, rewards, best_c, best_s)
    }
}

rollout_val : I32, I32 -> I32
rollout_val = |leaf, iter| {
    bias = ((leaf * 37 + 13) % 60) + 20
    noise = ((iter * 19 + leaf * 7) % 41) - 20
    r = bias + noise
    if r < 0 { 0 } else if r > 100 { 100 } else { r }
}

run_mcts : I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
run_mcts = |iter, limit, visits, rewards| if iter >= limit {
    (visits, rewards)
} else {
    pv0 = get_at(visits, 0) + 1
    c1 = best_child(0, 1, pv0, visits, rewards, 1, -1)
    pv1 = get_at(visits, to_u64(c1)) + 1
    c2 = best_child(0, c1 * 4 + 1, pv1, visits, rewards, c1 * 4 + 1, -1)
    pv2 = get_at(visits, to_u64(c2)) + 1
    c3 = best_child(0, c2 * 4 + 1, pv2, visits, rewards, c2 * 4 + 1, -1)
    rew = rollout_val(c3, iter)
    v1 = set_at(visits, 0, pv0)
    v2 = set_at(v1, to_u64(c1), pv1)
    v3 = set_at(v2, to_u64(c2), pv2)
    v4 = set_at(v3, to_u64(c3), get_at(v3, to_u64(c3)) + 1)
    r1 = set_at(rewards, 0, get_at(rewards, 0) + rew)
    r2 = set_at(r1, to_u64(c1), get_at(r1, to_u64(c1)) + rew)
    r3 = set_at(r2, to_u64(c2), get_at(r2, to_u64(c2)) + rew)
    r4 = set_at(r3, to_u64(c3), get_at(r3, to_u64(c3)) + rew)
    run_mcts(iter + 1, limit, v4, r4)
}

digest : I32, I32, List(I32), List(I32), I32 -> I32
digest = |i, n, visits, rewards, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    v = get_at(visits, u) * 7 + get_at(rewards, u)
    digest(i + 1, n, visits, rewards, I64.to_i32_wrap((I32.to_i64(acc) * 17 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    visits = init_zeros(0, 85, List.with_capacity(85))
    rewards = init_zeros(0, 85, List.with_capacity(85))
    (v2, r2) = run_mcts(0, 260, visits, rewards)
    digest(0, 85, v2, r2, 19)
}
