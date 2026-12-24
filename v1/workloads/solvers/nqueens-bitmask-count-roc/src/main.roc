app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

# Bitmask N-Queens backtracking solver
try_bits : I32, I32, I32, I32, I32, I32 -> I32
try_bits = |avail, full_mask, cols, diag1, diag2, acc|
    if avail == 0 {
        acc
    } else {
        # Isolate lowest set bit: bit = avail & (-avail)
        bit = avail.bitwise_and(-avail)
        next_avail = avail - bit
        sub = solve_nq(
            full_mask,
            cols.bitwise_or(bit),
            (diag1.bitwise_or(bit) * 2).bitwise_and(full_mask),
            (diag2.bitwise_or(bit)) // 2,
        )
        try_bits(next_avail, full_mask, cols, diag1, diag2, acc + sub)
    }

solve_nq : I32, I32, I32, I32 -> I32
solve_nq = |full_mask, cols, diag1, diag2|
    if cols == full_mask {
        1
    } else {
        blocked = cols.bitwise_or(diag1).bitwise_or(diag2)
        avail = full_mask.bitwise_and(full_mask - blocked)
        try_bits(avail, full_mask, cols, diag1, diag2, 0)
    }

pow2 : I32, I32 -> I32
pow2 = |k, acc| if k <= 0 { acc } else { pow2(k - 1, acc * 2) }

run_sizes : I32, I32 -> I32
run_sizes = |n, acc|
    if n > 11 {
        acc
    } else {
        full_mask = pow2(n, 1) - 1
        cnt = solve_nq(full_mask, 0, 0, 0)
        run_sizes(n + 1, norm_mod(acc * 31 + cnt * 7 + n))
    }

main! = || run_sizes(4, 89)
