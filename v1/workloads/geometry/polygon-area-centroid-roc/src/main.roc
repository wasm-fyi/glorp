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

isqrt_loop : I32, I32 -> I32
isqrt_loop = |n, x| {
    nx = (x + n // x) // 2
    if nx >= x { x } else { isqrt_loop(n, nx) }
}

isqrt : I32 -> I32
isqrt = |n| if n <= 1 { n } else { isqrt_loop(n, n // 2 + 1) }

cos_tab : List(I32)
cos_tab = [100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38, 0, 38, 71, 92]

sin_tab : List(I32)
sin_tab = [0, 38, 71, 92, 100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38]

poly_metrics : I32, I32, I32, List(I32), List(I32), I64, I32, I32, I32, I32, I32 -> I32
poly_metrics = |i, n, p, px, py, area2, perim, minx, maxx, miny, maxy| if i >= n {
    abs_a = if area2 < 0 { -area2 } else { area2 }
    bbox = (maxx - minx) + (maxy - miny)
    I64.to_i32_wrap((abs_a + I32.to_i64(perim * 17 + bbox * 31 + p)) % I32.to_i64(mod_val))
} else {
    nxt = (i + 1) % n
    xi = get_at(px, to_u64(i))
    yi = get_at(py, to_u64(i))
    xn = get_at(px, to_u64(nxt))
    yn = get_at(py, to_u64(nxt))
    cross = I32.to_i64(xi) * I32.to_i64(yn) - I32.to_i64(xn) * I32.to_i64(yi)
    dx = xn - xi
    dy = yn - yi
    edge = isqrt(dx * dx + dy * dy)
    mnx = if xi < minx { xi } else { minx }
    mxx = if xi > maxx { xi } else { maxx }
    mny = if yi < miny { yi } else { miny }
    mxy = if yi > maxy { yi } else { maxy }
    poly_metrics(i + 1, n, p, px, py, area2 + cross, perim + edge, mnx, mxx, mny, mxy)
}

build_poly : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
build_poly = |i, n, p, px, py| if i >= n {
    (px, py)
} else {
    r = 40 + ((i * 17 + p * 23) % 55)
    c = get_at(cos_tab, to_u64(i % 16))
    s = get_at(sin_tab, to_u64(i % 16))
    x = (r * c) // 10 + (p * 7)
    y = (r * s) // 10 + (p * 5)
    build_poly(i + 1, n, p, List.append(px, x), List.append(py, y))
}

run_polys : I32, I32, I32 -> I32
run_polys = |p, np, acc| if p >= np {
    acc
} else {
    (px, py) = build_poly(0, 16, p, List.with_capacity(16), List.with_capacity(16))
    m = poly_metrics(0, 16, p, px, py, 0, 0, 99999, -99999, 99999, -99999)
    run_polys(p + 1, np, I64.to_i32_wrap((I32.to_i64(acc) * 29 + I32.to_i64(m)) % I32.to_i64(mod_val)))
}

main! = || {
    run_polys(0, 36, 23)
}
