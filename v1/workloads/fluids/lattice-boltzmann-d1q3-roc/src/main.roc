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

init_f : I32, I32, I32, List(I32) -> List(I32)
init_f = |i, n, base, acc| if i >= n {
    acc
} else {
    bump = if i >= 24 and i < 36 { 400 } else { 0 }
    init_f(i + 1, n, base, List.append(acc, base + bump))
}

collide_stream : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
collide_stream = |i, n, f0, fp, fm, n0, np, nm| if i >= n {
    (n0, np, nm)
} else {
    u = to_u64(i)
    a0 = get_at(f0, u)
    ap = get_at(fp, u)
    am = get_at(fm, u)
    rho = a0 + ap + am
    mom = ap - am
    feq0 = (rho * 2) // 3
    feqp = (rho // 6) + (mom // 2)
    feqm = (rho // 6) - (mom // 2)
    c0 = a0 + ((feq0 - a0) * 3) // 4
    cp = ap + ((feqp - ap) * 3) // 4
    cm = am + ((feqm - am) * 3) // 4
    right = to_u64((i + 1) % n)
    left = to_u64((i + n - 1) % n)
    collide_stream(i + 1, n, f0, fp, fm, set_at(n0, u, c0), set_at(np, right, cp), set_at(nm, left, cm))
}

run_lbm : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
run_lbm = |t, nt, f0, fp, fm, n0, np, nm| if t >= nt {
    (f0, fp, fm)
} else {
    (n0b, npb, nmb) = collide_stream(0, 64, f0, fp, fm, n0, np, nm)
    run_lbm(t + 1, nt, n0b, npb, nmb, f0, fp, fm)
}

digest : I32, I32, List(I32), List(I32), List(I32), I32 -> I32
digest = |i, n, f0, fp, fm, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    rho = get_at(f0, u) + get_at(fp, u) + get_at(fm, u)
    mom = get_at(fp, u) - get_at(fm, u)
    v = rho + (if mom < 0 { -mom } else { mom })
    digest(i + 1, n, f0, fp, fm, I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    f0 = init_f(0, 64, 6666, List.with_capacity(64))
    fp = init_f(0, 64, 1750, List.with_capacity(64))
    fm = init_f(0, 64, 1584, List.with_capacity(64))
    n0 = init_f(0, 64, 0, List.with_capacity(64))
    np = init_f(0, 64, 0, List.with_capacity(64))
    nm = init_f(0, 64, 0, List.with_capacity(64))
    (e0, ep, em) = run_lbm(0, 45, f0, fp, fm, n0, np, nm)
    digest(0, 64, e0, ep, em, 23)
}
