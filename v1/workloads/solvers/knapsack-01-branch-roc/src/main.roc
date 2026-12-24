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

make_zeros : I32, List(I32) -> List(I32)
make_zeros = |n, xs|
    if n <= 0 { xs } else { make_zeros(n - 1, List.append(xs, 0)) }

# Reverse-capacity 1D DP update for a single item (weight, value)
dp_weight_loop : List(I32), I32, I32, I32 -> List(I32)
dp_weight_loop = |dp, w, wt, val|
    if w < wt {
        dp
    } else {
        cur = get_i(dp, w.to_u64_wrap())
        cand = get_i(dp, (w - wt).to_u64_wrap()) + val
        dp2 = if cand > cur { set_i(dp, w.to_u64_wrap(), cand) } else { dp }
        dp_weight_loop(dp2, w - 1, wt, val)
    }

dp_items_loop : List(I32), I32, I32, I32, I32 -> List(I32)
dp_items_loop = |dp, i, n_items, cap, seed|
    if i >= n_items {
        dp
    } else {
        wt = ((seed * 17 + i * 29 + 5) % 27) + 4
        val = ((seed * 43 + i * 67 + 13) % 120) + 15
        dp2 = dp_weight_loop(dp, cap, wt, val)
        dp_items_loop(dp2, i + 1, n_items, cap, seed)
    }

hash_dp : List(I32), I32, I32, I32 -> I32
hash_dp = |dp, i, cap, acc|
    if i > cap {
        acc
    } else {
        hash_dp(dp, i + 1, cap, norm_mod(acc * 31 + get_i(dp, i.to_u64_wrap())))
    }

run_instances : I32, I32 -> I32
run_instances = |inst, acc|
    if inst >= 12 {
        acc
    } else {
        cap = 128
        dp0 = make_zeros(cap + 1, [])
        dp1 = dp_items_loop(dp0, 0, 28, cap, 101 + inst * 37)
        best = get_i(dp1, cap.to_u64_wrap())
        acc2 = hash_dp(dp1, 0, cap, norm_mod(acc * 17 + best))
        run_instances(inst + 1, acc2)
    }

main! = || run_instances(0, 83)
