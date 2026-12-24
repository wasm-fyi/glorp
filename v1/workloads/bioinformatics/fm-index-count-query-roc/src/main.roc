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

# Generate text over alphabet {1,2,3,4} terminated by sentinel 0
gen_text : U64, U64, I32, List(I32) -> List(I32)
gen_text = |i, n, seed, xs|
    if i >= n {
        List.append(xs, 0)
    } else {
        ns = (seed * 67 + 29) % 257
        gen_text(i + 1, n, ns, List.append(xs, (ns % 4) + 1))
    }

# Compare two cyclic rotations of text at indices a and b
cmp_rot : U64, U64, U64, U64, List(I32) -> I32
cmp_rot = |step, a, b, n, txt|
    if step >= n {
        0
    } else {
        ca = get_i(txt, (a + step) % n)
        cb = get_i(txt, (b + step) % n)
        if ca < cb { -1 } else if ca > cb { 1 } else { cmp_rot(step + 1, a, b, n, txt) }
    }

# Insertion sort suffix array SA[0..n)
insert_sa : U64, I32, U64, List(I32), List(I32) -> List(I32)
insert_sa = |j, key, n, txt, sa|
    if j == 0 {
        set_i(sa, 0, key)
    } else {
        prev = get_i(sa, j - 1)
        if cmp_rot(0, I32.to_u64_wrap(prev), I32.to_u64_wrap(key), n, txt) > 0 {
            insert_sa(j - 1, key, n, txt, set_i(sa, j, prev))
        } else {
            set_i(sa, j, key)
        }
    }

build_sa : U64, U64, List(I32), List(I32) -> List(I32)
build_sa = |i, n, txt, sa|
    if i >= n {
        sa
    } else {
        sa1 = List.append(sa, U64.to_i32_wrap(i))
        sa2 = insert_sa(i, U64.to_i32_wrap(i), n, txt, sa1)
        build_sa(i + 1, n, txt, sa2)
    }

# Build BWT last column from suffix array
build_bwt : U64, U64, List(I32), List(I32), List(I32) -> List(I32)
build_bwt = |i, n, txt, sa, bwt|
    if i >= n {
        bwt
    } else {
        pos = I32.to_u64_wrap(get_i(sa, i))
        prev = if pos == 0 { n - 1 } else { pos - 1 }
        build_bwt(i + 1, n, txt, sa, List.append(bwt, get_i(txt, prev)))
    }

# Count occurrences of symbol c in bwt[0..limit)
occ : U64, U64, I32, List(I32), I32 -> I32
occ = |i, limit, c, bwt, cnt|
    if i >= limit {
        cnt
    } else {
        add = if get_i(bwt, i) == c { 1 } else { 0 }
        occ(i + 1, limit, c, bwt, cnt + add)
    }

# Count symbols strictly less than c in bwt (FM-index C[c])
count_less : U64, U64, I32, List(I32), I32 -> I32
count_less = |i, n, c, bwt, cnt|
    if i >= n {
        cnt
    } else {
        add = if get_i(bwt, i) < c { 1 } else { 0 }
        count_less(i + 1, n, c, bwt, cnt + add)
    }

# Backward search for a 3-symbol pattern (p0, p1, p2)
query_pat : I32, I32, I32, U64, List(I32) -> I32
query_pat = |p0, p1, p2, n, bwt| {
    l1 = count_less(0, n, p2, bwt, 0) + occ(0, 0, p2, bwt, 0)
    r1 = count_less(0, n, p2, bwt, 0) + occ(0, n, p2, bwt, 0)
    l2 = count_less(0, n, p1, bwt, 0) + occ(0, I32.to_u64_wrap(l1), p1, bwt, 0)
    r2 = count_less(0, n, p1, bwt, 0) + occ(0, I32.to_u64_wrap(r1), p1, bwt, 0)
    l3 = count_less(0, n, p0, bwt, 0) + occ(0, I32.to_u64_wrap(l2), p0, bwt, 0)
    r3 = count_less(0, n, p0, bwt, 0) + occ(0, I32.to_u64_wrap(r2), p0, bwt, 0)
    if r3 > l3 { r3 - l3 } else { 0 }
}

run_queries : I32, U64, List(I32), I32 -> I32
run_queries = |q, n, bwt, acc|
    if q >= 64 {
        acc
    } else {
        p0 = (q // 16) + 1
        p1 = ((q // 4) % 4) + 1
        p2 = (q % 4) + 1
        cnt = query_pat(p0, p1, p2, n, bwt)
        run_queries(q + 1, n, bwt, (acc * 31 + cnt * 7 + q) % 16777213)
    }

main! = || {
    txt = gen_text(0, 64, 19, [])
    n = List.len(txt)
    sa = build_sa(0, n, txt, [])
    bwt = build_bwt(0, n, txt, sa, [])
    res = run_queries(0, n, bwt, 13) % 16777213
    res
}
