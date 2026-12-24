app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i64 : List(I64), U64 -> I64
get_i64 = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i64 : List(I64), U64, I64 -> List(I64)
set_i64 = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros64 : I32, List(I64) -> List(I64)
make_zeros64 = |n, xs|
    if n <= 0 { xs } else { make_zeros64(n - 1, List.append(xs, 0)) }

# Smooth integer-scaled degree-4 polynomial P(x) for x in [0..1024] (scale 1024)
eval_poly : I64, I32 -> I64
eval_poly = |x, poly_id| {
    c4 = (poly_id % 3 + 1).to_i64()
    c3 = ((poly_id * 5) % 7 + 2).to_i64()
    c2 = ((poly_id * 3) % 11 + 4).to_i64()
    c1 = ((poly_id * 7) % 13 + 3).to_i64()
    c0 = (poly_id * 19 + 100).to_i64()
    # Horner in fixed-point scale 1024
    r1 = (c4 * x) // 1024 + c3
    r2 = (r1 * x) // 1024 + c2 * 4
    r3 = (r2 * x) // 1024 + c1 * 16
    (r3 * x) // 1024 + c0 * 64
}

trap_sum : I64, I64, I32, I32, I32, I64 -> I64
trap_sum = |a, h, i, n, poly_id, acc|
    if i >= n {
        acc
    } else {
        x = a + i.to_i64() * h
        trap_sum(a, h, i + 1, n, poly_id, acc + eval_poly(x, poly_id))
    }

# Trapezoidal estimate with n = 2^k panels over [a, b]
trap_level : I64, I64, I32, I32 -> I64
trap_level = |a, b, n, poly_id| {
    h = (b - a) // n.to_i64()
    ends = (eval_poly(a, poly_id) + eval_poly(b, poly_id)) // 2
    interior = trap_sum(a, h, 1, n, poly_id, 0)
    (ends + interior) * h
}

# Richardson extrapolation across row k of Romberg table (6x6)
richardson_cols : List(I64), I32, I32, I64 -> List(I64)
richardson_cols = |tbl, k, j, pow4|
    if j > k {
        tbl
    } else {
        r_kj1 = get_i64(tbl, (k * 6 + j - 1).to_u64_wrap())
        r_k1j1 = get_i64(tbl, ((k - 1) * 6 + j - 1).to_u64_wrap())
        val = (pow4 * r_kj1 - r_k1j1) // (pow4 - 1)
        richardson_cols(set_i64(tbl, (k * 6 + j).to_u64_wrap(), val), k, j + 1, pow4 * 4)
    }

romberg_rows : List(I64), I64, I64, I32, I32, I32 -> List(I64)
romberg_rows = |tbl, a, b, k, n, poly_id|
    if k >= 6 {
        tbl
    } else {
        t0 = trap_level(a, b, n, poly_id)
        tbl1 = set_i64(tbl, (k * 6).to_u64_wrap(), t0)
        tbl2 = richardson_cols(tbl1, k, 1, 4)
        romberg_rows(tbl2, a, b, k + 1, n * 2, poly_id)
    }

run_polys : I32, I32 -> I32
run_polys = |pid, acc|
    if pid >= 20 {
        acc
    } else {
        a = ((pid % 4) * 64).to_i64()
        b = a + 768
        tbl = romberg_rows(make_zeros64(36, []), a, b, 0, 1, pid)
        est = get_i64(tbl, 35)
        est_i32 = (est % mod_val.to_i64()).to_i32_wrap()
        run_polys(pid + 1, norm_mod(acc * 31 + est_i32))
    }

main! = || run_polys(0, 59)
