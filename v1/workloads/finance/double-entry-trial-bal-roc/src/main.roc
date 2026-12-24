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

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

post_journals : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
post_journals = |i, n, seed, debits, credits| if i >= n {
    (debits, credits)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    amt = 100 + (s2 % 4900)
    split = 10 + ((s2 // 17) % (amt - 20))
    rem = amt - split
    a1 = (s2 // 3) % 32
    a2 = (a1 + 1 + ((s2 // 11) % 30)) % 32
    a3 = (a2 + 1 + ((s2 // 23) % 29)) % 32
    if (i % 2) == 0 {
        d1 = set_at(debits, to_u64(a1), get_at(debits, to_u64(a1)) + split)
        d2 = set_at(d1, to_u64(a2), get_at(d1, to_u64(a2)) + rem)
        c1 = set_at(credits, to_u64(a3), get_at(credits, to_u64(a3)) + amt)
        post_journals(i + 1, n, s2, d2, c1)
    } else {
        d1 = set_at(debits, to_u64(a1), get_at(debits, to_u64(a1)) + amt)
        c1 = set_at(credits, to_u64(a2), get_at(credits, to_u64(a2)) + split)
        c2 = set_at(c1, to_u64(a3), get_at(c1, to_u64(a3)) + rem)
        post_journals(i + 1, n, s2, d1, c2)
    }
}

trial_balance : I32, I32, List(I32), List(I32), I64, I64, I32 -> (I64, I64, I32)
trial_balance = |i, n, debits, credits, td, tc, acc| if i >= n {
    (td, tc, acc)
} else {
    d = get_at(debits, to_u64(i))
    c = get_at(credits, to_u64(i))
    net = if d >= c { d - c } else { c - d }
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 31 + I32.to_i64(net + i + 1)) % I32.to_i64(mod_val))
    trial_balance(i + 1, n, debits, credits, td + I32.to_i64(d), tc + I32.to_i64(c), acc2)
}

main! = || {
    debits = init_zeros(0, 32, List.with_capacity(32))
    credits = init_zeros(0, 32, List.with_capacity(32))
    (deb2, cred2) = post_journals(0, 400, 55109, debits, credits)
    (td, tc, acc) = trial_balance(0, 32, deb2, cred2, 0, 0, 19)
    diff = td - tc
    (acc + 1009 + I64.to_i32_wrap((td + diff) % 100003)) % mod_val
}
