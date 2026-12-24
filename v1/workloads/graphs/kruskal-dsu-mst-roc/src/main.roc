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

init_parent : I32, I32, List(I32) -> List(I32)
init_parent = |i, n, acc| if i >= n { acc } else { init_parent(i + 1, n, List.append(acc, i)) }

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

insert_edge : I32, I32, I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
insert_edge = |j, eu, ev, ew, us, vs, ws| if j < 0 {
    (set_at(us, 0, eu), set_at(vs, 0, ev), set_at(ws, 0, ew))
} else {
    wj = get_at(ws, to_u64(j))
    if wj > ew {
        us2 = set_at(us, to_u64(j + 1), get_at(us, to_u64(j)))
        vs2 = set_at(vs, to_u64(j + 1), get_at(vs, to_u64(j)))
        ws2 = set_at(ws, to_u64(j + 1), wj)
        insert_edge(j - 1, eu, ev, ew, us2, vs2, ws2)
    } else {
        (set_at(us, to_u64(j + 1), eu), set_at(vs, to_u64(j + 1), ev), set_at(ws, to_u64(j + 1), ew))
    }
}

build_sorted_edges : I32, I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
build_sorted_edges = |i, n, seed, us, vs, ws| if i >= n {
    (us, vs, ws)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    eu = if i < 47 { i } else { s2 % 48 }
    ev = if i < 47 { i + 1 } else { (eu + 1 + ((s2 // 48) % 47)) % 48 }
    ew = 1 + ((s2 // 1024) % 500)
    (u2, v2, w2) = insert_edge(i - 1, eu, ev, ew, List.append(us, 0), List.append(vs, 0), List.append(ws, 0))
    build_sorted_edges(i + 1, n, s2, u2, v2, w2)
}

dsu_find : I32, List(I32) -> (I32, List(I32))
dsu_find = |x, par| {
    p = get_at(par, to_u64(x))
    if p == x {
        (x, par)
    } else {
        (root, par2) = dsu_find(p, par)
        (root, set_at(par2, to_u64(x), root))
    }
}

kruskal_step : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), I32, I32, I32 -> I32
kruskal_step = |i, m, us, vs, ws, par, rank, edges, total_w, acc| if i >= m or edges >= 47 {
    (acc + total_w * 37 + edges * 19) % mod_val
} else {
    ui = to_u64(i)
    (ru, par1) = dsu_find(get_at(us, ui), par)
    (rv, par2) = dsu_find(get_at(vs, ui), par1)
    if ru == rv {
        kruskal_step(i + 1, m, us, vs, ws, par2, rank, edges, total_w, acc)
    } else {
        rku = get_at(rank, to_u64(ru))
        rkv = get_at(rank, to_u64(rv))
        (par3, rank3) = if rku < rkv {
            (set_at(par2, to_u64(ru), rv), rank)
        } else if rku > rkv {
            (set_at(par2, to_u64(rv), ru), rank)
        } else {
            (set_at(par2, to_u64(rv), ru), set_at(rank, to_u64(ru), rku + 1))
        }
        w = get_at(ws, ui)
        acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 17 + I32.to_i64(w + ru + rv)) % I32.to_i64(mod_val))
        kruskal_step(i + 1, m, us, vs, ws, par3, rank3, edges + 1, total_w + w, acc2)
    }
}

main! = || {
    (us, vs, ws) = build_sorted_edges(0, 160, 81929, List.with_capacity(160), List.with_capacity(160), List.with_capacity(160))
    par = init_parent(0, 48, List.with_capacity(48))
    rank = init_zeros(0, 48, List.with_capacity(48))
    kruskal_step(0, 160, us, vs, ws, par, rank, 0, 0, 23)
}
