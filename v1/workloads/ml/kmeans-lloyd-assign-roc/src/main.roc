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

make_zeros : U64, U64, List(I32) -> List(I32)
make_zeros = |i, n, acc|
    if i >= n { acc } else { make_zeros(i + 1, n, List.append(acc, 0)) }

build_pts : U64, U64, List(I32) -> List(I32)
build_pts = |i, n, acc|
    if i >= n * 4 {
        acc
    } else {
        pt = i // 4
        d = i % 4
        cl = (pt % 6).to_i32_wrap()
        center = (cl * 40 + d.to_i32_wrap() * 25) % 200
        jitter = ((pt.to_i32_wrap() * 19 + d.to_i32_wrap() * 31) % 30) - 15
        build_pts(i + 1, n, List.append(acc, center + jitter))
    }

build_centroids : U64, List(I32) -> List(I32)
build_centroids = |i, acc|
    if i >= 24 {
        acc
    } else {
        build_centroids(i + 1, List.append(acc, ((i.to_i32_wrap() * 47 + 13) % 200)))
    }

dist2 : List(I32), U64, List(I32), U64 -> I32
dist2 = |pts, pbase, cents, cbase| {
    d0 = get_i32(pts, pbase) - get_i32(cents, cbase)
    d1 = get_i32(pts, pbase + 1) - get_i32(cents, cbase + 1)
    d2 = get_i32(pts, pbase + 2) - get_i32(cents, cbase + 2)
    d3 = get_i32(pts, pbase + 3) - get_i32(cents, cbase + 3)
    d0 * d0 + d1 * d1 + d2 * d2 + d3 * d3
}

nearest_c : List(I32), U64, List(I32), U64, U64, I32 -> U64
nearest_c = |pts, pbase, cents, c, best_c, best_d|
    if c >= 6 {
        best_c
    } else {
        d = dist2(pts, pbase, cents, c * 4)
        if d < best_d { nearest_c(pts, pbase, cents, c + 1, c, d) } else { nearest_c(pts, pbase, cents, c + 1, best_c, best_d) }
    }

accum_assign : List(I32), List(I32), U64, List(I32), List(I32), I32 -> (List(I32), List(I32), I32)
accum_assign = |pts, cents, p, sums, cnts, h|
    if p >= 96 {
        (sums, cnts, h)
    } else {
        pb = p * 4
        c = nearest_c(pts, pb, cents, 0, 0, 2147483647)
        cb = c * 4
        s1 = set_i32(sums, cb, get_i32(sums, cb) + get_i32(pts, pb))
        s2 = set_i32(s1, cb + 1, get_i32(s1, cb + 1) + get_i32(pts, pb + 1))
        s3 = set_i32(s2, cb + 2, get_i32(s2, cb + 2) + get_i32(pts, pb + 2))
        s4 = set_i32(s3, cb + 3, get_i32(s3, cb + 3) + get_i32(pts, pb + 3))
        nc = set_i32(cnts, c, get_i32(cnts, c) + 1)
        accum_assign(pts, cents, p + 1, s4, nc, mod_p(h * 13 + c.to_i32_wrap() + 1))
    }

recompute : List(I32), List(I32), List(I32), U64 -> List(I32)
recompute = |cents, sums, cnts, c|
    if c >= 6 {
        cents
    } else {
        cnt = get_i32(cnts, c)
        ncents = if cnt > 0 {
            cb = c * 4
            c1 = set_i32(cents, cb, get_i32(sums, cb) // cnt)
            c2 = set_i32(c1, cb + 1, get_i32(sums, cb + 1) // cnt)
            c3 = set_i32(c2, cb + 2, get_i32(sums, cb + 2) // cnt)
            set_i32(c3, cb + 3, get_i32(sums, cb + 3) // cnt)
        } else {
            cents
        }
        recompute(ncents, sums, cnts, c + 1)
    }

lloyd : List(I32), List(I32), U64, I32 -> I32
lloyd = |pts, cents, iter, acc|
    if iter >= 8 {
        acc
    } else {
        (sums, cnts, h) = accum_assign(pts, cents, 0, make_zeros(0, 24, []), make_zeros(0, 6, []), acc)
        ncents = recompute(cents, sums, cnts, 0)
        lloyd(pts, ncents, iter + 1, mod_p(h + get_i32(ncents, 0) + get_i32(ncents, 23)))
    }

main! : () => I32
main! = || {
    pts = build_pts(0, 96, [])
    cents = build_centroids(0, [])
    lloyd(pts, cents, 0, 0)
}
