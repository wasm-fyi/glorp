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

build_train : U64, U64, List(I32) -> List(I32)
build_train = |i, n, acc|
    if i >= n * 7 {
        acc
    } else {
        idx = i // 7
        col = i % 7
        cls = (idx % 4).to_i32_wrap()
        v = if col == 6 {
            cls
        } else {
            (cls * 35 + ((idx.to_i32_wrap() * 23 + col.to_i32_wrap() * 17) % 40)) % 160
        }
        build_train(i + 1, n, List.append(acc, v))
    }

l1_dist : List(I32), U64, I32, I32, I32, I32, I32, I32 -> I32
l1_dist = |tr, base, q0, q1, q2, q3, q4, q5|
    abs_i32(get_i32(tr, base) - q0)
        + abs_i32(get_i32(tr, base + 1) - q1)
        + abs_i32(get_i32(tr, base + 2) - q2)
        + abs_i32(get_i32(tr, base + 3) - q3)
        + abs_i32(get_i32(tr, base + 4) - q4)
        + abs_i32(get_i32(tr, base + 5) - q5)

insert_top5 : List(I32), List(I32), I32, I32, U64 -> (List(I32), List(I32))
insert_top5 = |dists, lbls, d, lbl, k|
    if k >= 5 {
        (dists, lbls)
    } else {
        cur_d = get_i32(dists, k)
        if d < cur_d {
            cur_l = get_i32(lbls, k)
            insert_top5(set_i32(dists, k, d), set_i32(lbls, k, lbl), cur_d, cur_l, k + 1)
        } else {
            insert_top5(dists, lbls, d, lbl, k + 1)
        }
    }

scan_train : List(I32), U64, I32, I32, I32, I32, I32, I32, List(I32), List(I32) -> List(I32)
scan_train = |tr, i, q0, q1, q2, q3, q4, q5, dists, lbls|
    if i >= 96 {
        lbls
    } else {
        d = l1_dist(tr, i * 7, q0, q1, q2, q3, q4, q5)
        lbl = get_i32(tr, i * 7 + 6)
        (nd, nl) = insert_top5(dists, lbls, d, lbl, 0)
        scan_train(tr, i + 1, q0, q1, q2, q3, q4, q5, nd, nl)
    }

vote_class : List(I32) -> I32
vote_class = |lbls| {
    c0 = (if get_i32(lbls, 0) == 0 { 1 } else { 0 }) + (if get_i32(lbls, 1) == 0 { 1 } else { 0 }) + (if get_i32(lbls, 2) == 0 { 1 } else { 0 }) + (if get_i32(lbls, 3) == 0 { 1 } else { 0 }) + (if get_i32(lbls, 4) == 0 { 1 } else { 0 })
    c1 = (if get_i32(lbls, 0) == 1 { 1 } else { 0 }) + (if get_i32(lbls, 1) == 1 { 1 } else { 0 }) + (if get_i32(lbls, 2) == 1 { 1 } else { 0 }) + (if get_i32(lbls, 3) == 1 { 1 } else { 0 }) + (if get_i32(lbls, 4) == 1 { 1 } else { 0 })
    c2 = (if get_i32(lbls, 0) == 2 { 1 } else { 0 }) + (if get_i32(lbls, 1) == 2 { 1 } else { 0 }) + (if get_i32(lbls, 2) == 2 { 1 } else { 0 }) + (if get_i32(lbls, 3) == 2 { 1 } else { 0 }) + (if get_i32(lbls, 4) == 2 { 1 } else { 0 })
    c3 = 5 - c0 - c1 - c2
    if c0 >= c1 and c0 >= c2 and c0 >= c3 { 0 } else if c1 >= c2 and c1 >= c3 { 1 } else if c2 >= c3 { 2 } else { 3 }
}

classify_all : List(I32), U64, List(I32), List(I32), I32 -> I32
classify_all = |tr, q, d_init, l_init, acc|
    if q >= 48 {
        acc
    } else {
        qi = q.to_i32_wrap()
        q0 = (qi * 37 + 11) % 160
        q1 = (qi * 53 + 29) % 160
        q2 = (qi * 19 + 41) % 160
        q3 = (qi * 71 + 7) % 160
        q4 = (qi * 23 + 67) % 160
        q5 = (qi * 43 + 83) % 160
        d_reset = set_i32(set_i32(set_i32(set_i32(set_i32(d_init, 0, 999999), 1, 999999), 2, 999999), 3, 999999), 4, 999999)
        lbls = scan_train(tr, 0, q0, q1, q2, q3, q4, q5, d_reset, l_init)
        pred = vote_class(lbls)
        classify_all(tr, q + 1, d_reset, lbls, mod_p(acc * 13 + pred + 1))
    }

main! : () => I32
main! = || {
    tr = build_train(0, 96, [])
    classify_all(tr, 0, [999999, 999999, 999999, 999999, 999999], [0, 0, 0, 0, 0], 0)
}
