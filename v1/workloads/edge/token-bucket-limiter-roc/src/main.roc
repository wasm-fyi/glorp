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

init_list : U64, U64, I32, List(I32) -> List(I32)
init_list = |i, n, val, acc| if i >= n {
    acc
} else {
    init_list(i + 1, n, val, List.append(acc, val))
}

min_i32 : I32, I32 -> I32
min_i32 = |a, b| if a < b { a } else { b }

step_requests : I32, I32, I32, List(I32), List(I32), I32, I32, I32 -> (List(I32), I32, I32, I32)
step_requests = |i, n, seed, tokens, last_ts, admitted, rejected, acc| if i >= n {
    (tokens, admitted, rejected, acc)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    tenant = s2 % 32
    t_idx = to_u64(tenant)
    now = i * 3 + (s2 % 5)
    cost = 50 + ((s2 // 32) % 220)
    cap = 1000 + tenant * 25
    rate = 12 + (tenant % 7) * 3
    prev_tok = get_at(tokens, t_idx)
    prev_ts = get_at(last_ts, t_idx)
    elapsed = if now > prev_ts { now - prev_ts } else { 0 }
    refilled = min_i32(cap, prev_tok + elapsed * rate)
    last_ts2 = set_at(last_ts, t_idx, now)
    if refilled >= cost {
        rem = refilled - cost
        tokens2 = set_at(tokens, t_idx, rem)
        acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 31 + I32.to_i64(rem + tenant + 1)) % I32.to_i64(mod_val))
        step_requests(i + 1, n, s2, tokens2, last_ts2, admitted + 1, rejected, acc2)
    } else {
        tokens2 = set_at(tokens, t_idx, refilled)
        acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 31 + I32.to_i64(refilled + 7)) % I32.to_i64(mod_val))
        step_requests(i + 1, n, s2, tokens2, last_ts2, admitted, rejected + 1, acc2)
    }
}

sum_list : U64, U64, List(I32), I32 -> I32
sum_list = |i, n, xs, acc| if i >= n {
    acc
} else {
    v = get_at(xs, i)
    sum_list(i + 1, n, xs, (acc + v) % mod_val)
}

main! = || {
    tokens = init_list(0, 32, 600, List.with_capacity(32))
    last_ts = init_list(0, 32, 0, List.with_capacity(32))
    (tokens_end, admitted, rejected, acc) = step_requests(0, 500, 42197, tokens, last_ts, 0, 0, 17)
    rem_sum = sum_list(0, 32, tokens_end, 0)
    (acc + admitted * 131 + rejected * 17 + rem_sum) % mod_val
}
