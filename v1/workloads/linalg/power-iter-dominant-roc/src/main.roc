app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i32 : List(I32), U64, I32 -> List(I32)
set_i32 = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(ys) => ys
        Err(_) => xs
    }

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { 0 - x } else { x }

build_sym : U64, U64, I32, List(I32) -> List(I32)
build_sym = |i, n, seed, acc|
    if i >= n * n {
        acc
    } else {
        r = i // n
        c = i % n
        a = if r < c { r } else { c }
        b = if r < c { c } else { r }
        v = if a == b {
            160 + ((a.to_i32_wrap() * 19 + seed * 11) % 80)
        } else {
            10 + ((a.to_i32_wrap() * 23 + b.to_i32_wrap() * 13 + seed * 7) % 45)
        }
        build_sym(i + 1, n, seed, List.append(acc, v))
    }

init_vec : U64, U64, List(I32) -> List(I32)
init_vec = |i, n, acc|
    if i >= n { acc } else { init_vec(i + 1, n, List.append(acc, 1024 + (i.to_i32_wrap() * 17))) }

row_dot : List(I32), List(I32), U64, U64, U64, I64 -> I64
row_dot = |m, v, base, c, n, acc|
    if c >= n {
        acc
    } else {
        row_dot(m, v, base, c + 1, n, acc + get_i32(m, base + c).to_i64() * get_i32(v, c).to_i64())
    }

matvec : List(I32), List(I32), List(I32), U64, U64, I32 -> (List(I32), I32)
matvec = |m, v, dst, r, n, max_v|
    if r >= n {
        (dst, max_v)
    } else {
        s = (row_dot(m, v, r * n, 0, n, 0) // 1024).to_i32_wrap()
        av = abs_i32(s)
        nmax = if av > max_v { av } else { max_v }
        matvec(m, v, set_i32(dst, r, s), r + 1, n, nmax)
    }

normalize : List(I32), U64, U64, I32 -> List(I32)
normalize = |v, i, n, max_v|
    if i >= n or max_v == 0 {
        v
    } else {
        nv = ((get_i32(v, i).to_i64() * 4096) // max_v.to_i64()).to_i32_wrap()
        normalize(set_i32(v, i, nv), i + 1, n, max_v)
    }

power_loop : List(I32), List(I32), List(I32), U64, U64, I32 -> (List(I32), I32)
power_loop = |m, v, tmp, n, iter, last_ev|
    if iter >= 24 {
        (v, last_ev)
    } else {
        (nv, mv) = matvec(m, v, tmp, 0, n, 1)
        v_norm = normalize(nv, 0, n, mv)
        power_loop(m, v_norm, v, n, iter + 1, mv)
    }

run_mats : I32, I32 -> I32
run_mats = |t, acc|
    if t >= 12 {
        acc
    } else {
        m = build_sym(0, 16, t + 1, [])
        v0 = init_vec(0, 16, [])
        tmp = init_vec(0, 16, [])
        (vf, ev) = power_loop(m, v0, tmp, 16, 0, 0)
        nacc = mod_p(acc * 37 + ev + get_i32(vf, 0) + get_i32(vf, 15))
        run_mats(t + 1, nacc)
    }

main! : () => I32
main! = || run_mats(0, 0)
