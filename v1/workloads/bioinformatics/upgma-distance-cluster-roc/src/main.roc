app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

# Build symmetric N x N evolutionary distance matrix (scaled by 100)
init_dist : U64, U64, U64, I32, List(I32) -> List(I32)
init_dist = |r, c, n, seed, mat|
    if r >= n {
        mat
    } else if c >= n {
        init_dist(r + 1, 0, n, seed, mat)
    } else {
        val = if r == c {
            0
        } else {
            lo = if r < c { r } else { c }
            hi = if r < c { c } else { r }
            (((U64.to_i32_wrap(lo) * 53 + U64.to_i32_wrap(hi) * 97 + seed) * 31) % 900) + 100
        }
        init_dist(r, c + 1, n, seed, List.append(mat, val))
    }

init_sizes : U64, U64, List(I32) -> List(I32)
init_sizes = |i, n, xs|
    if i >= n { xs } else { init_sizes(i + 1, n, List.append(xs, 1)) }

# Find minimum distance active pair (best_a, best_b)
find_min_pair : U64, U64, U64, List(I32), List(I32), U64, U64, I32 -> (U64, U64, I32)
find_min_pair = |i, j, n, mat, sizes, ba, bb, bd|
    if i >= n {
        (ba, bb, bd)
    } else if get_i(sizes, i) == 0 {
        find_min_pair(i + 1, i + 2, n, mat, sizes, ba, bb, bd)
    } else if j >= n {
        find_min_pair(i + 1, i + 2, n, mat, sizes, ba, bb, bd)
    } else if get_i(sizes, j) == 0 {
        find_min_pair(i, j + 1, n, mat, sizes, ba, bb, bd)
    } else {
        d = get_i(mat, i * n + j)
        if d < bd {
            find_min_pair(i, j + 1, n, mat, sizes, i, j, d)
        } else {
            find_min_pair(i, j + 1, n, mat, sizes, ba, bb, bd)
        }
    }

# Update distances from merged cluster a (absorbing b) to all active k
update_dists : U64, U64, U64, U64, I32, I32, List(I32), List(I32) -> List(I32)
update_dists = |k, a, b, n, sa, sb, sizes, mat|
    if k >= n {
        mat
    } else if k == a or k == b or get_i(sizes, k) == 0 {
        update_dists(k + 1, a, b, n, sa, sb, sizes, mat)
    } else {
        da = get_i(mat, a * n + k)
        db = get_i(mat, b * n + k)
        nd = (da * sa + db * sb) // (sa + sb)
        m1 = set_i(mat, a * n + k, nd)
        m2 = set_i(m1, k * n + a, nd)
        update_dists(k + 1, a, b, n, sa, sb, sizes, m2)
    }

upgma_step : U64, U64, List(I32), List(I32), I32 -> I32
upgma_step = |rem, n, mat, sizes, acc|
    if rem <= 1 {
        acc
    } else {
        (a, b, d) = find_min_pair(0, 1, n, mat, sizes, 0, 1, 1000000)
        sa = get_i(sizes, a)
        sb = get_i(sizes, b)
        mat2 = update_dists(0, a, b, n, sa, sb, sizes, mat)
        s1 = set_i(sizes, a, sa + sb)
        s2 = set_i(s1, b, 0)
        acc2 = (acc * 31 + d + U64.to_i32_wrap(a) * 17 + U64.to_i32_wrap(b)) % 16777213
        upgma_step(rem - 1, n, mat2, s2, acc2)
    }

run_trials : I32, I32 -> I32
run_trials = |t, acc|
    if t >= 4 {
        acc
    } else {
        n = 18
        mat = init_dist(0, 0, n, 11 + t * 43, [])
        sizes = init_sizes(0, n, [])
        out = upgma_step(n, n, mat, sizes, acc)
        run_trials(t + 1, out)
    }

main! = || {
    res = run_trials(0, 37) % 16777213
    res
}
