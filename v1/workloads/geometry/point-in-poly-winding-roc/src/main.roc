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

cos_tab : List(I32)
cos_tab = [100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38, 0, 38, 71, 92]

sin_tab : List(I32)
sin_tab = [0, 38, 71, 92, 100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38]

build_star : I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
build_star = |i, n, px, py| if i >= n {
    (px, py)
} else {
    r = if (i % 2) == 0 { 90 } else { 38 }
    c = get_at(cos_tab, to_u64(i % 16))
    s = get_at(sin_tab, to_u64(i % 16))
    build_star(i + 1, n, List.append(px, (r * c) // 10), List.append(py, (r * s) // 10))
}

is_left : I32, I32, I32, I32, I32, I32 -> I64
is_left = |x0, y0, x1, y1, px, py| {
    I32.to_i64(x1 - x0) * I32.to_i64(py - y0) - I32.to_i64(px - x0) * I32.to_i64(y1 - y0)
}

winding_num : I32, I32, I32, I32, List(I32), List(I32), I32 -> I32
winding_num = |i, n, qx, qy, px, py, wn| if i >= n {
    wn
} else {
    nxt = (i + 1) % n
    x0 = get_at(px, to_u64(i))
    y0 = get_at(py, to_u64(i))
    x1 = get_at(px, to_u64(nxt))
    y1 = get_at(py, to_u64(nxt))
    wn2 = if y0 <= qy {
        if y1 > qy and is_left(x0, y0, x1, y1, qx, qy) > 0 { wn + 1 } else { wn }
    } else {
        if y1 <= qy and is_left(x0, y0, x1, y1, qx, qy) < 0 { wn - 1 } else { wn }
    }
    winding_num(i + 1, n, qx, qy, px, py, wn2)
}

test_queries : I32, I32, I32, List(I32), List(I32), I32, I32 -> I32
test_queries = |q, nq, seed, px, py, inside, acc| if q >= nq {
    (acc + inside * 257) % mod_val
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1664525 + 1013904223) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    qx = (s2 % 2000) - 1000
    qy = ((s2 // 2000) % 2000) - 1000
    wn = winding_num(0, 16, qx, qy, px, py, 0)
    ins = if wn != 0 { 1 } else { 0 }
    acc2 = (acc * 17 + ins * (q + 1) + (wn + 4)) % mod_val
    test_queries(q + 1, nq, s2, px, py, inside + ins, acc2)
}

main! = || {
    (px, py) = build_star(0, 16, List.with_capacity(16), List.with_capacity(16))
    test_queries(0, 360, 44917, px, py, 0, 13)
}
