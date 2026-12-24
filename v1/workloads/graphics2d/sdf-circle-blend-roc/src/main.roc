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

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { -x } else { x }

isqrt_loop : I32, I32 -> I32
isqrt_loop = |n, x| {
    nx = (x + n // x) // 2
    if nx >= x { x } else { isqrt_loop(n, nx) }
}

isqrt : I32 -> I32
isqrt = |n| if n <= 1 { n } else { isqrt_loop(n, n // 2 + 1) }

smin : I32, I32, I32 -> I32
smin = |a, b, k| {
    diff = abs_i32(a - b)
    h = if k > diff { k - diff } else { 0 }
    mn = if a < b { a } else { b }
    mn - ((h * h) // (4 * k))
}

cx_list : List(I32)
cx_list = [80, 140, 210, 110, 185, 245]

cy_list : List(I32)
cy_list = [90, 150, 110, 220, 210, 180]

cr_list : List(I32)
cr_list = [55, 62, 50, 58, 64, 48]

eval_circles : I32, I32, I32, I32, I32 -> I32
eval_circles = |c, nc, px, py, cur_d| if c >= nc {
    cur_d
} else {
    u = to_u64(c)
    dx = px - get_at(cx_list, u)
    dy = py - get_at(cy_list, u)
    d = isqrt(dx * dx + dy * dy) - get_at(cr_list, u)
    d_next = if c == 0 { d } else { smin(cur_d, d, 32) }
    eval_circles(c + 1, nc, px, py, d_next)
}

raster_tile : I32, I32, I32, I32 -> I32
raster_tile = |y, x, inside, acc| if y >= 32 {
    (acc + inside * 197) % mod_val
} else if x >= 32 {
    raster_tile(y + 1, 0, inside, acc)
} else {
    d = eval_circles(0, 6, x * 10 + 5, y * 10 + 5, 0)
    ins2 = if d <= 0 { inside + 1 } else { inside }
    val = (d + 1000) % 4096
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 13 + I32.to_i64(val)) % I32.to_i64(mod_val))
    raster_tile(y, x + 1, ins2, acc2)
}

main! = || {
    raster_tile(0, 0, 0, 23)
}
