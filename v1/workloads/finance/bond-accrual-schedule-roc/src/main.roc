app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

accrue_bond : I32, I32, I64, I64, I64, I64, I64, I64, I64 -> I64
accrue_bond = |p, periods, face, cpn_bps, ytm_bps, book_val, df, pv_acc, amort_acc| if p > periods {
    (pv_acc + amort_acc + book_val) % I32.to_i64(mod_val)
} else {
    coupon = (face * cpn_bps) // 20000
    eff_int = (book_val * ytm_bps) // 20000
    amort = eff_int - coupon
    book2 = book_val + amort
    df2 = (df * 20000) // (20000 + ytm_bps)
    cf = if p == periods { coupon + face } else { coupon }
    pv = (cf * df2) // 1000000
    abs_am = if amort < 0 { -amort } else { amort }
    accrue_bond(p + 1, periods, face, cpn_bps, ytm_bps, book2, df2, (pv_acc + pv) % I32.to_i64(mod_val), (amort_acc + abs_am) % I32.to_i64(mod_val))
}

run_portfolio : I32, I32, I32 -> I32
run_portfolio = |b, n, acc| if b >= n {
    acc
} else {
    face = I32.to_i64(100000 + (b % 5) * 25000)
    cpn_bps = I32.to_i64(325 + (b * 37) % 350)
    ytm_bps = I32.to_i64(300 + (b * 53) % 400)
    periods = 10 + (b % 14)
    init_book = (face * I32.to_i64(9400 + (b * 113) % 1200)) // 10000
    res = accrue_bond(1, periods, face, cpn_bps, ytm_bps, init_book, 1000000, 0, 0)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 29 + res) % I32.to_i64(mod_val))
    run_portfolio(b + 1, n, acc2)
}

main! = || {
    run_portfolio(0, 48, 37)
}
