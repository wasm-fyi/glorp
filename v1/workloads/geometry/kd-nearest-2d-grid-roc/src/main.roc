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

build_pts : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
build_pts = |i, n, seed, px, py| if i >= n {
    (px, py)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    x = s2 % 1024
    y = (s2 // 1024) % 1024
    build_pts(i + 1, n, s2, List.append(px, x), List.append(py, y))
}

insert_pt : I32, I32, I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
insert_pt = |j, lo_bound, axis, kx, ky, px, py| if j < lo_bound {
    (set_at(px, to_u64(j + 1), kx), set_at(py, to_u64(j + 1), ky))
} else {
    xj = get_at(px, to_u64(j))
    yj = get_at(py, to_u64(j))
    cmp = if axis == 0 { xj > kx } else { yj > ky }
    if cmp {
        px2 = set_at(px, to_u64(j + 1), xj)
        py2 = set_at(py, to_u64(j + 1), yj)
        insert_pt(j - 1, lo_bound, axis, kx, ky, px2, py2)
    } else {
        (set_at(px, to_u64(j + 1), kx), set_at(py, to_u64(j + 1), ky))
    }
}

sort_slice : I32, I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
sort_slice = |i, lo, hi, axis, px, py| if i >= hi {
    (px, py)
} else {
    (px2, py2) = insert_pt(i - 1, lo, axis, get_at(px, to_u64(i)), get_at(py, to_u64(i)), px, py)
    sort_slice(i + 1, lo, hi, axis, px2, py2)
}

build_kd : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
build_kd = |lo, hi, depth, px, py| if hi - lo <= 1 {
    (px, py)
} else {
    axis = depth % 2
    (px1, py1) = sort_slice(lo + 1, lo, hi, axis, px, py)
    mid = (lo + hi) // 2
    (px2, py2) = build_kd(lo, mid, depth + 1, px1, py1)
    build_kd(mid + 1, hi, depth + 1, px2, py2)
}

kd_nn : I32, I32, I32, I32, I32, List(I32), List(I32), I32 -> I32
kd_nn = |lo, hi, depth, qx, qy, px, py, best_d2| if lo >= hi {
    best_d2
} else {
    mid = (lo + hi) // 2
    mx = get_at(px, to_u64(mid))
    my = get_at(py, to_u64(mid))
    dx = qx - mx
    dy = qy - my
    d2 = dx * dx + dy * dy
    b1 = if d2 < best_d2 { d2 } else { best_d2 }
    diff = if (depth % 2) == 0 { qx - mx } else { qy - my }
    if diff < 0 {
        b2 = kd_nn(lo, mid, depth + 1, qx, qy, px, py, b1)
        if diff * diff < b2 { kd_nn(mid + 1, hi, depth + 1, qx, qy, px, py, b2) } else { b2 }
    } else {
        b2 = kd_nn(mid + 1, hi, depth + 1, qx, qy, px, py, b1)
        if diff * diff < b2 { kd_nn(lo, mid, depth + 1, qx, qy, px, py, b2) } else { b2 }
    }
}

run_queries : I32, I32, I32, List(I32), List(I32), I32 -> I32
run_queries = |q, nq, seed, px, py, acc| if q >= nq {
    acc
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1664525 + 1013904223) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    qx = s2 % 1024
    qy = (s2 // 1024) % 1024
    d2 = kd_nn(0, 64, 0, qx, qy, px, py, 99999999)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 23 + I32.to_i64(d2 % 100000)) % I32.to_i64(mod_val))
    run_queries(q + 1, nq, s2, px, py, acc2)
}

main! = || {
    (px0, py0) = build_pts(0, 64, 71933, List.with_capacity(64), List.with_capacity(64))
    (px, py) = build_kd(0, 64, 0, px0, py0)
    run_queries(0, 140, 19381, px, py, 17)
}
