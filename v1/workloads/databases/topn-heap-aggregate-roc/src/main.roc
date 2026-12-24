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

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Stream 500 synthetic orders into 64 revenue group buckets
agg_orders : I32, I32, List(I32) -> List(I32)
agg_orders = |i, seed, rev|
    if i >= 500 {
        rev
    } else {
        ns = (seed * 173 + 53) % 4093
        grp = I32.to_u64_wrap(ns % 64)
        amt = ((ns // 64) % 80) + 5
        agg_orders(i + 1, ns, set_i(rev, grp, get_i(rev, grp) + amt))
    }

# Min-heap of size K=12 packed in flat List(I32) of 24 elements:
# [0..12) = revenue, [12..24) = group_id
sift_down : U64, U64, List(I32) -> List(I32)
sift_down = |idx, k, heap| {
    left = idx * 2 + 1
    right = idx * 2 + 2
    s1 = if left < k and get_i(heap, left) < get_i(heap, idx) { left } else { idx }
    smallest = if right < k and get_i(heap, right) < get_i(heap, s1) { right } else { s1 }
    if smallest == idx {
        heap
    } else {
        rv_i = get_i(heap, idx)
        id_i = get_i(heap, k + idx)
        rv_s = get_i(heap, smallest)
        id_s = get_i(heap, k + smallest)
        h1 = set_i(set_i(heap, idx, rv_s), k + idx, id_s)
        h2 = set_i(set_i(h1, smallest, rv_i), k + smallest, id_i)
        sift_down(smallest, k, h2)
    }
}

sift_up : U64, U64, List(I32) -> List(I32)
sift_up = |idx, k, heap|
    if idx == 0 {
        heap
    } else {
        par = (idx - 1) // 2
        if get_i(heap, idx) < get_i(heap, par) {
            rv_i = get_i(heap, idx)
            id_i = get_i(heap, k + idx)
            rv_p = get_i(heap, par)
            id_p = get_i(heap, k + par)
            h1 = set_i(set_i(heap, idx, rv_p), k + idx, id_p)
            h2 = set_i(set_i(h1, par, rv_i), k + par, id_i)
            sift_up(par, k, h2)
        } else {
            heap
        }
    }

# Feed all 64 revenue groups into bounded min-heap of size K=12
maintain_topn : U64, U64, List(I32), List(I32) -> List(I32)
maintain_topn = |g, k, rev, heap|
    if g >= 64 {
        heap
    } else {
        r = get_i(rev, g)
        gid = U64.to_i32_wrap(g)
        if g < k {
            h1 = set_i(set_i(heap, g, r), k + g, gid)
            maintain_topn(g + 1, k, rev, sift_up(g, k, h1))
        } else if r > get_i(heap, 0) {
            h1 = set_i(set_i(heap, 0, r), k, gid)
            maintain_topn(g + 1, k, rev, sift_down(0, k, h1))
        } else {
            maintain_topn(g + 1, k, rev, heap)
        }
    }

# Extract top-K in ascending order via repeated pop-min
drain_heap : U64, U64, List(I32), I32 -> I32
drain_heap = |rem, k, heap, acc|
    if rem == 0 {
        acc
    } else {
        top_r = get_i(heap, 0)
        top_g = get_i(heap, k)
        acc2 = (acc * 31 + top_r * 7 + top_g) % 16777213
        last = rem - 1
        h1 = set_i(set_i(heap, 0, get_i(heap, last)), k, get_i(heap, k + last))
        drain_heap(last, k, sift_down(0, last, h1), acc2)
    }

main! = || {
    rev = agg_orders(0, 31, zeros(0, 64, []))
    heap = maintain_topn(0, 12, rev, zeros(0, 24, []))
    drain_heap(12, 12, heap, 19) % 16777213
}
