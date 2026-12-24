app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 2147483647
    }

build_postings : U64, U64, I32, I32, I32, List(I32) -> List(I32)
build_postings = |i, n, cur, step, seed, acc|
    if i >= n {
        acc
    } else {
        gap = 1 + ((i.to_i32_wrap() * seed + 7) % step)
        ncur = cur + gap
        build_postings(i + 1, n, ncur, step, seed, List.append(acc, ncur))
    }

bsearch : List(I32), U64, U64, I32 -> U64
bsearch = |xs, lo, hi, target|
    if lo >= hi {
        lo
    } else {
        mid = lo + (hi - lo) // 2
        if get_i32(xs, mid) < target {
            bsearch(xs, mid + 1, hi, target)
        } else {
            bsearch(xs, lo, mid, target)
        }
    }

gallop_bound : List(I32), U64, U64, I32 -> U64
gallop_bound = |xs, pos, step, target| {
    n = List.len(xs)
    next = pos + step
    if next >= n or get_i32(xs, next) >= target {
        hi = if next < n { next + 1 } else { n }
        bsearch(xs, pos, hi, target)
    } else {
        gallop_bound(xs, next, step * 2, target)
    }
}

intersect : List(I32), List(I32), U64, U64, I32, I32 -> I32
intersect = |a, b, ia, ib, cnt, acc|
    if ia >= List.len(a) or ib >= List.len(b) {
        mod_p(acc * 37 + cnt)
    } else {
        va = get_i32(a, ia)
        vb = get_i32(b, ib)
        if va == vb {
            intersect(a, b, ia + 1, ib + 1, cnt + 1, mod_p(acc * 31 + va))
        } else if va < vb {
            nia = gallop_bound(a, ia + 1, 1, vb)
            intersect(a, b, nia, ib, cnt, acc)
        } else {
            nib = gallop_bound(b, ib + 1, 1, va)
            intersect(a, b, ia, nib, cnt, acc)
        }
    }

main! : () => I32
main! = || {
    p1 = build_postings(0, 600, 0, 5, 11, [])
    p2 = build_postings(0, 1200, 0, 3, 17, [])
    p3 = build_postings(0, 400, 0, 7, 23, [])
    c1 = intersect(p1, p2, 0, 0, 0, 0)
    c2 = intersect(p2, p3, 0, 0, 0, c1)
    intersect(p1, p3, 0, 0, 0, c2)
}
