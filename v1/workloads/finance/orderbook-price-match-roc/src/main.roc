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

match_buy : I32, I32, I32, List(I32), I32, I32 -> (I32, List(I32), I32, I32)
match_buy = |p, limit_p, rem, asks, vol, notl| if p > limit_p or rem <= 0 {
    (rem, asks, vol, notl)
} else {
    avail = get_at(asks, to_u64(p))
    if avail <= 0 {
        match_buy(p + 1, limit_p, rem, asks, vol, notl)
    } else {
        fill = if rem < avail { rem } else { avail }
        asks2 = set_at(asks, to_u64(p), avail - fill)
        notl2 = (notl + fill * (100 + p)) % mod_val
        match_buy(p + 1, limit_p, rem - fill, asks2, vol + fill, notl2)
    }
}

match_sell : I32, I32, I32, List(I32), I32, I32 -> (I32, List(I32), I32, I32)
match_sell = |p, limit_p, rem, bids, vol, notl| if p < limit_p or rem <= 0 {
    (rem, bids, vol, notl)
} else {
    avail = get_at(bids, to_u64(p))
    if avail <= 0 {
        match_sell(p - 1, limit_p, rem, bids, vol, notl)
    } else {
        fill = if rem < avail { rem } else { avail }
        bids2 = set_at(bids, to_u64(p), avail - fill)
        notl2 = (notl + fill * (100 + p)) % mod_val
        match_sell(p - 1, limit_p, rem - fill, bids2, vol + fill, notl2)
    }
}

run_orders : I32, I32, I32, List(I32), List(I32), I32, I32 -> (List(I32), List(I32), I32, I32)
run_orders = |i, n, seed, bids, asks, vol, notl| if i >= n {
    (bids, asks, vol, notl)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1664525 + 1013904223) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    is_buy = (s2 % 2) == 0
    price = (s2 // 2) % 32
    qty = 5 + ((s2 // 64) % 40)
    if is_buy {
        (rem, asks2, v2, n2) = match_buy(0, price, qty, asks, vol, notl)
        bids2 = if rem > 0 {
            set_at(bids, to_u64(price), get_at(bids, to_u64(price)) + rem)
        } else {
            bids
        }
        run_orders(i + 1, n, s2, bids2, asks2, v2, n2)
    } else {
        (rem, bids2, v2, n2) = match_sell(31, price, qty, bids, vol, notl)
        asks2 = if rem > 0 {
            set_at(asks, to_u64(price), get_at(asks, to_u64(price)) + rem)
        } else {
            asks
        }
        run_orders(i + 1, n, s2, bids2, asks2, v2, n2)
    }
}

sum_book : U64, U64, List(I32), List(I32), I32 -> I32
sum_book = |i, n, bids, asks, acc| if i >= n {
    acc
} else {
    v = get_at(bids, i) * 3 + get_at(asks, i) * 5
    sum_book(i + 1, n, bids, asks, (acc + v) % mod_val)
}

main! = || {
    bids = init_zeros(0, 32, List.with_capacity(32))
    asks = init_zeros(0, 32, List.with_capacity(32))
    (bids2, asks2, vol, notl) = run_orders(0, 420, 77321, bids, asks, 0, 17)
    (notl + vol * 13 + sum_book(0, 32, bids2, asks2, 0)) % mod_val
}
