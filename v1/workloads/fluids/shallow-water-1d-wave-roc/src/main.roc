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

init_h : I32, I32, List(I32) -> List(I32)
init_h = |i, n, acc| if i >= n {
    acc
} else {
    d = i - 20
    bump = if d * d < 36 { (36 - d * d) * 12 } else { 0 }
    init_h(i + 1, n, List.append(acc, 1000 + bump))
}

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

flux_hu : I32, I32 -> I32
flux_hu = |h, hu| {
    safe_h = if h < 100 { 100 } else { h }
    t1 = (I32.to_i64(hu) * I32.to_i64(hu)) // I32.to_i64(safe_h)
    t2 = (I32.to_i64(h) * I32.to_i64(h) * 49) // 10000
    I64.to_i32_wrap(t1 + t2)
}

step_cells : I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32))
step_cells = |i, n, h, hu, nh, nhu| if i >= n - 1 {
    nh1 = set_at(nh, 0, get_at(nh, 1))
    nh2 = set_at(nh1, to_u64(n - 1), get_at(nh1, to_u64(n - 2)))
    nhu1 = set_at(nhu, 0, -get_at(nhu, 1))
    nhu2 = set_at(nhu1, to_u64(n - 1), -get_at(nhu1, to_u64(n - 2)))
    (nh2, nhu2)
} else {
    hl = get_at(h, to_u64(i - 1))
    hr = get_at(h, to_u64(i + 1))
    hul = get_at(hu, to_u64(i - 1))
    hur = get_at(hu, to_u64(i + 1))
    h_new = ((hl + hr) // 2) - ((hur - hul) // 8)
    f_l = flux_hu(hl, hul)
    f_r = flux_hu(hr, hur)
    hu_new = ((hul + hur) // 2) - ((f_r - f_l) // 8)
    h_clamped = if h_new < 200 { 200 } else if h_new > 3000 { 3000 } else { h_new }
    step_cells(i + 1, n, h, hu, set_at(nh, to_u64(i), h_clamped), set_at(nhu, to_u64(i), hu_new))
}

run_sim : I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32))
run_sim = |t, nt, h, hu, nh, nhu| if t >= nt {
    (h, hu)
} else {
    (nh2, nhu2) = step_cells(1, 64, h, hu, nh, nhu)
    run_sim(t + 1, nt, nh2, nhu2, h, hu)
}

digest : I32, I32, List(I32), List(I32), I32 -> I32
digest = |i, n, h, hu, acc| if i >= n {
    acc
} else {
    v = get_at(h, to_u64(i)) + (if get_at(hu, to_u64(i)) < 0 { -get_at(hu, to_u64(i)) } else { get_at(hu, to_u64(i)) })
    digest(i + 1, n, h, hu, I64.to_i32_wrap((I32.to_i64(acc) * 17 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    h = init_h(0, 64, List.with_capacity(64))
    hu = init_zeros(0, 64, List.with_capacity(64))
    nh = init_zeros(0, 64, List.with_capacity(64))
    nhu = init_zeros(0, 64, List.with_capacity(64))
    (h_end, hu_end) = run_sim(0, 40, h, hu, nh, nhu)
    digest(0, 64, h_end, hu_end, 19)
}
