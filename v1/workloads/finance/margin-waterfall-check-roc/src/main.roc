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

build_haircuts : List(I32)
build_haircuts = [200, 500, 1200, 2000, 3000, 4500]

shock_bps : I32, I32 -> I32
shock_bps = |scen, asset| {
    base = (scen + 1) * 250 + asset * 320
    if base > 5500 { 5500 } else { base }
}

eval_assets : I32, I32, I32, I32, List(I32), I64, I64 -> (I64, I64)
eval_assets = |a, n, port, scen, haircuts, col_acc, req_acc| if a >= n {
    (col_acc, req_acc)
} else {
    mv = I32.to_i64(15000 + ((port * 977 + a * 1301) % 45000))
    sh = I32.to_i64(shock_bps(scen, a))
    stressed = (mv * (10000 - sh)) // 10000
    hc = I32.to_i64(get_at(haircuts, to_u64(a)))
    elig = (stressed * (10000 - hc)) // 10000
    margin_req = (stressed * (1000 + hc)) // 10000
    eval_assets(a + 1, n, port, scen, haircuts, col_acc + elig, req_acc + margin_req)
}

run_scenarios : I32, I32, I32, List(I32), I32, I32 -> (I32, I32)
run_scenarios = |sc, nsc, port, haircuts, calls, acc| if sc >= nsc {
    (calls, acc)
} else {
    (elig_col, req_m) = eval_assets(0, 6, port, sc, haircuts, 0, 0)
    debt = I32.to_i64(95000 + (port * 3119) % 75000)
    total_need = debt + req_m
    shortfall = if total_need > elig_col { total_need - elig_col } else { 0 }
    surplus = if elig_col > total_need { elig_col - total_need } else { 0 }
    c2 = if shortfall > 0 { calls + 1 } else { calls }
    term = (shortfall * 3 + surplus) % I32.to_i64(mod_val)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 19 + term) % I32.to_i64(mod_val))
    run_scenarios(sc + 1, nsc, port, haircuts, c2, acc2)
}

run_portfolios : I32, I32, List(I32), I32, I32 -> I32
run_portfolios = |p, np, haircuts, total_calls, acc| if p >= np {
    (acc + total_calls * 409) % mod_val
} else {
    (c2, a2) = run_scenarios(0, 5, p, haircuts, total_calls, acc)
    run_portfolios(p + 1, np, haircuts, c2, a2)
}

main! = || {
    run_portfolios(0, 30, build_haircuts, 0, 43)
}
