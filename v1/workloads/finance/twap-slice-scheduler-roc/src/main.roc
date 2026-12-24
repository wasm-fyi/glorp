app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

build_profile : I32, I32, List(I32) -> List(I32)
build_profile = |i, n, acc| if i >= n {
    acc
} else {
    d = if i < 6 { 6 - i } else { i - 5 }
    w = 10 + d * d * 3
    build_profile(i + 1, n, List.append(acc, w))
}

sum_profile : I32, I32, List(I32), I32 -> I32
sum_profile = |i, n, prof, acc| if i >= n { acc } else { sum_profile(i + 1, n, prof, acc + get_at(prof, to_u64(i))) }

exec_slices : I32, I32, I32, I32, I32, I32, List(I32), I32, I32, I32 -> I32
exec_slices = |s, ns, order_id, rem_qty, base_px, wsum, prof, drift, fees, cost_acc| if s >= ns {
    (cost_acc + fees * 7) % mod_val
} else {
    w = get_at(prof, to_u64(s))
    slice_qty = if s == ns - 1 { rem_qty } else { (rem_qty * w) // wsum }
    q = if slice_qty < 1 { 1 } else if slice_qty > rem_qty { rem_qty } else { slice_qty }
    mkt_move = ((order_id * 17 + s * 31 + drift) % 19) - 9
    impact = (q * 3) // 100
    exec_px = base_px + drift + mkt_move + impact
    notional = I32.to_i64(q) * I32.to_i64(exec_px)
    fee = I64.to_i32_wrap((notional * 3) // 10000)
    shortfall = I64.to_i32_wrap((I32.to_i64(q) * I32.to_i64(exec_px - base_px)) % I32.to_i64(mod_val))
    sf_pos = if shortfall < 0 { shortfall + mod_val } else { shortfall }
    next_acc = (cost_acc + sf_pos + I64.to_i32_wrap(notional % I32.to_i64(mod_val))) % mod_val
    exec_slices(s + 1, ns, order_id, rem_qty - q, base_px, wsum, prof, drift + (impact // 2) + (mkt_move // 3), (fees + fee) % mod_val, next_acc)
}

run_orders : I32, I32, List(I32), I32, I32 -> I32
run_orders = |o, n, prof, wsum, acc| if o >= n {
    acc
} else {
    qty = 2400 + (o * 571) % 3600
    px = 10000 + (o * 317) % 4500
    res = exec_slices(0, 12, o, qty, px, wsum, prof, 0, 0, 0)
    run_orders(o + 1, n, prof, wsum, (acc * 13 + res) % mod_val)
}

main! = || {
    prof = build_profile(0, 12, List.with_capacity(12))
    wsum = sum_profile(0, 12, prof, 0)
    run_orders(0, 32, prof, wsum, 29)
}
