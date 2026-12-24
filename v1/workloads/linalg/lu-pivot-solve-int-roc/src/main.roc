app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { 0 - x } else { x }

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

build_mat : U64, U64, I32, List(I32) -> List(I32)
build_mat = |i, n, seed, acc|
    if i >= n * n {
        acc
    } else {
        r = i // n
        c = i % n
        v = if r == c {
            4096 + ((r.to_i32_wrap() * 73 + seed * 19) % 512)
        } else {
            (((r.to_i32_wrap() * 31 + c.to_i32_wrap() * 17 + seed * 13) % 160) - 80)
        }
        build_mat(i + 1, n, seed, List.append(acc, v))
    }

build_rhs : U64, U64, I32, List(I32) -> List(I32)
build_rhs = |i, n, seed, acc|
    if i >= n {
        acc
    } else {
        v = ((i.to_i32_wrap() * 131 + seed * 47) % 2048) - 1024
        build_rhs(i + 1, n, seed, List.append(acc, v * 16))
    }

find_pivot : List(I32), U64, U64, U64, U64, I32 -> U64
find_pivot = |a, n, col, r, best_r, best_v|
    if r >= n {
        best_r
    } else {
        v = abs_i32(get_i32(a, r * n + col))
        if v > best_v { find_pivot(a, n, col, r + 1, r, v) } else { find_pivot(a, n, col, r + 1, best_r, best_v) }
    }

swap_rows : List(I32), U64, U64, U64, U64 -> List(I32)
swap_rows = |a, n, r1, r2, c|
    if c >= n or r1 == r2 {
        a
    } else {
        v1 = get_i32(a, r1 * n + c)
        v2 = get_i32(a, r2 * n + c)
        swap_rows(set_i32(set_i32(a, r1 * n + c, v2), r2 * n + c, v1), n, r1, r2, c + 1)
    }

elim_row : List(I32), U64, U64, U64, U64, I32 -> List(I32)
elim_row = |a, n, k, r, c, factor|
    if c >= n {
        a
    } else {
        cur = get_i32(a, r * n + c)
        piv_row = get_i32(a, k * n + c)
        nv = cur - ((factor.to_i64() * piv_row.to_i64()) // 1024).to_i32_wrap()
        elim_row(set_i32(a, r * n + c, nv), n, k, r, c + 1, factor)
    }

elim_below : List(I32), List(I32), U64, U64, U64, I32 -> (List(I32), List(I32))
elim_below = |a, b, n, k, r, piv|
    if r >= n {
        (a, b)
    } else {
        ar = get_i32(a, r * n + k)
        factor = if piv != 0 { ((ar.to_i64() * 1024) // piv.to_i64()).to_i32_wrap() } else { 0 }
        a2 = elim_row(set_i32(a, r * n + k, factor), n, k, r, k + 1, factor)
        br = get_i32(b, r) - ((factor.to_i64() * get_i32(b, k).to_i64()) // 1024).to_i32_wrap()
        elim_below(a2, set_i32(b, r, br), n, k, r + 1, piv)
    }

lu_elim : List(I32), List(I32), U64, U64 -> (List(I32), List(I32))
lu_elim = |a, b, n, k|
    if k + 1 >= n {
        (a, b)
    } else {
        p = find_pivot(a, n, k, k, k, -1)
        a1 = swap_rows(a, n, k, p, 0)
        bk = get_i32(b, k)
        bp = get_i32(b, p)
        b1 = set_i32(set_i32(b, k, bp), p, bk)
        piv = get_i32(a1, k * n + k)
        (a2, b2) = elim_below(a1, b1, n, k, k + 1, piv)
        lu_elim(a2, b2, n, k + 1)
    }

back_dot : List(I32), List(I32), U64, U64, U64, I64 -> I64
back_dot = |a, x, n, r, c, sum|
    if c >= n {
        sum
    } else {
        back_dot(a, x, n, r, c + 1, sum + get_i32(a, r * n + c).to_i64() * get_i32(x, c).to_i64())
    }

back_sub : List(I32), List(I32), List(I32), U64, U64 -> List(I32)
back_sub = |a, b, x, n, step|
    if step >= n {
        x
    } else {
        r = n - 1 - step
        rhs = get_i32(b, r).to_i64() * 1024 - back_dot(a, x, n, r, r + 1, 0)
        diag = get_i32(a, r * n + r).to_i64()
        xr = if diag != 0 { (rhs // diag).to_i32_wrap() } else { 0 }
        back_sub(a, b, set_i32(x, r, xr), n, step + 1)
    }

hash_vec : List(I32), U64, I32 -> I32
hash_vec = |x, i, acc|
    if i >= List.len(x) { acc } else { hash_vec(x, i + 1, mod_p(acc * 37 + get_i32(x, i))) }

run_trials : I32, I32 -> I32
run_trials = |t, acc|
    if t >= 10 {
        acc
    } else {
        a = build_mat(0, 12, t + 1, [])
        b = build_rhs(0, 12, t + 1, [])
        (u, b2) = lu_elim(a, b, 12, 0)
        x = back_sub(u, b2, build_rhs(0, 12, 0, []), 12, 0)
        run_trials(t + 1, hash_vec(x, 0, acc))
    }

main! : () => I32
main! = || run_trials(0, 0)
