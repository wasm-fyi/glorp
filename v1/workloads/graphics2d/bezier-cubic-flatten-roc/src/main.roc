app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { -x } else { x }

isqrt_loop : I32, I32 -> I32
isqrt_loop = |n, x| {
    nx = (x + n // x) // 2
    if nx >= x { x } else { isqrt_loop(n, nx) }
}

isqrt : I32 -> I32
isqrt = |n| if n <= 1 { n } else { isqrt_loop(n, n // 2 + 1) }

flatten_cubic : I32, I32, I32, I32, I32, I32, I32, I32, I32 -> (I32, I32, I32)
flatten_cubic = |x0, y0, x1, y1, x2, y2, x3, y3, depth| {
    d1 = abs_i32(x0 - 2 * x1 + x2) + abs_i32(y0 - 2 * y1 + y2)
    d2 = abs_i32(x1 - 2 * x2 + x3) + abs_i32(y1 - 2 * y2 + y3)
    flat = if d1 > d2 { d1 } else { d2 }
    if depth >= 6 or flat <= 24 {
        dx = x3 - x0
        dy = y3 - y0
        len = isqrt(dx * dx + dy * dy)
        h = (abs_i32(x3) * 7 + abs_i32(y3) * 13 + len) % mod_val
        (1, len, h)
    } else {
        x01 = (x0 + x1) // 2
        y01 = (y0 + y1) // 2
        x12 = (x1 + x2) // 2
        y12 = (y1 + y2) // 2
        x23 = (x2 + x3) // 2
        y23 = (y2 + y3) // 2
        x012 = (x01 + x12) // 2
        y012 = (y01 + y12) // 2
        x123 = (x12 + x23) // 2
        y123 = (y12 + y23) // 2
        xm = (x012 + x123) // 2
        ym = (y012 + y123) // 2
        (c1, l1, h1) = flatten_cubic(x0, y0, x01, y01, x012, y012, xm, ym, depth + 1)
        (c2, l2, h2) = flatten_cubic(xm, ym, x123, y123, x23, y23, x3, y3, depth + 1)
        (c1 + c2, l1 + l2, (h1 * 3 + h2) % mod_val)
    }
}

run_curves : I32, I32, I32, I32 -> I32
run_curves = |i, n, seed, acc| if i >= n {
    acc
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1664525 + 1013904223) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    x0 = (s2 % 400) - 200
    y0 = ((s2 // 400) % 400) - 200
    x1 = ((i * 97 + 31) % 600) - 300
    y1 = ((i * 131 + 59) % 600) - 300
    x2 = ((i * 173 + 83) % 600) - 300
    y2 = ((i * 53 + 19) % 600) - 300
    x3 = ((s2 // 1000) % 400) - 200
    y3 = ((i * 71 + 43) % 400) - 200
    (segs, len, h) = flatten_cubic(x0 * 4, y0 * 4, x1 * 4, y1 * 4, x2 * 4, y2 * 4, x3 * 4, y3 * 4, 0)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 29 + I32.to_i64(segs * 17 + len + h)) % I32.to_i64(mod_val))
    run_curves(i + 1, n, s2, acc2)
}

main! = || {
    run_curves(0, 24, 52183, 19)
}
