app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

# Modular exponentiation: (base^exp) % m using I64 (safe for m < 2^30)
pow_mod : I64, I64, I64, I64 -> I64
pow_mod = |base, exp, m, res|
    if exp <= 0 {
        res
    } else {
        next_res = if exp % 2 == 1 { (res * base) % m } else { res }
        next_base = (base * base) % m
        pow_mod(next_base, exp // 2, m, next_res)
    }

# Factor n - 1 = d * 2^s
factor_twos : I64, I32 -> (I64, I32)
factor_twos = |d, s|
    if d % 2 == 0 {
        factor_twos(d // 2, s + 1)
    } else {
        (d, s)
    }

square_check : I64, I64, I32, I32 -> Bool
square_check = |x, n, r, s|
    if r >= s {
        Bool.False
    } else {
        nx = (x * x) % n
        if nx == n - 1 {
            Bool.True
        } else {
            square_check(nx, n, r + 1, s)
        }
    }

witness_pass : I64, I64, I64, I32 -> Bool
witness_pass = |a, n, d, s| {
    if a % n == 0 {
        Bool.True
    } else {
        x = pow_mod(a, d, n, 1)
        if x == 1 or x == n - 1 {
            Bool.True
        } else {
            square_check(x, n, 1, s)
        }
    }
}

is_prime_mr : I64 -> Bool
is_prime_mr = |n|
    if n < 2 {
        Bool.False
    } else if n == 2 or n == 3 or n == 5 or n == 7 {
        Bool.True
    } else if n % 2 == 0 or n % 3 == 0 or n % 5 == 0 {
        Bool.False
    } else {
        (d, s) = factor_twos(n - 1, 0)
        if witness_pass(2, n, d, s) {
            if witness_pass(3, n, d, s) {
                if witness_pass(5, n, d, s) {
                    if witness_pass(7, n, d, s) {
                        witness_pass(11, n, d, s)
                    } else { Bool.False }
                } else { Bool.False }
            } else { Bool.False }
        } else { Bool.False }
    }

scan_odds : I64, I64, I32, I32 -> I32
scan_odds = |cur, limit, count, acc|
    if cur > limit {
        norm_mod(acc + count * 1009)
    } else if is_prime_mr(cur) {
        c_i32 = (cur % 1000003).to_i32_wrap()
        scan_odds(cur + 2, limit, count + 1, norm_mod(acc * 31 + c_i32))
    } else {
        scan_odds(cur + 2, limit, count, acc)
    }

main! = || {
    a1 = scan_odds(100001, 102001, 0, 17)
    a2 = scan_odds(999901, 1001501, 0, a1)
    a2
}
