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

init_list : I32, I32, I32, List(I32) -> List(I32)
init_list = |i, n, val, acc| if i >= n { acc } else { init_list(i + 1, n, val, List.append(acc, val)) }

build_adj : I32, I32, List(I32) -> List(I32)
build_adj = |i, n, acc| if i >= n {
    acc
} else {
    u = i // 3
    k = i % 3
    cluster = u // 6
    target = if k == 0 {
        cluster * 6 + ((u + 1) % 6)
    } else if k == 1 {
        if (u % 6) == 5 and cluster < 7 { (cluster + 1) * 6 } else { cluster * 6 + ((u + 2) % 6) }
    } else {
        (u * 7 + 11) % 48
    }
    build_adj(i + 1, n, List.append(acc, target))
}

pop_scc : I32, I32, List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), I32, I32)
pop_scc = |root, cid, tstack, on_st, comp, tsp, sz| {
    w = get_at(tstack, to_u64(tsp - 1))
    on2 = set_at(on_st, to_u64(w), 0)
    comp2 = set_at(comp, to_u64(w), cid)
    if w == root {
        (on2, comp2, tsp - 1, sz + 1)
    } else {
        pop_scc(root, cid, tstack, on2, comp2, tsp - 1, sz + 1)
    }
}

dfs_iter : List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), I32, I32, I32, I32, I32 -> (List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), I32, I32, I32, I32)
dfs_iter = |adj, disc, low, on_st, comp, tstack, cnode, cedge, csp, tsp, timer, num_scc, acc| if csp <= 0 {
    (disc, low, on_st, comp, tstack, cnode, cedge, tsp, timer, num_scc, acc)
} else {
    top = to_u64(csp - 1)
    u = get_at(cnode, top)
    ei = get_at(cedge, top)
    if ei < 3 {
        v = get_at(adj, to_u64(u * 3 + ei))
        cedge2 = set_at(cedge, top, ei + 1)
        dv = get_at(disc, to_u64(v))
        if dv < 0 {
            disc2 = set_at(disc, to_u64(v), timer)
            low2 = set_at(low, to_u64(v), timer)
            on2 = set_at(on_st, to_u64(v), 1)
            ts2 = set_at(tstack, to_u64(tsp), v)
            cn2 = set_at(cnode, to_u64(csp), v)
            ce2 = set_at(cedge2, to_u64(csp), 0)
            dfs_iter(adj, disc2, low2, on2, comp, ts2, cn2, ce2, csp + 1, tsp + 1, timer + 1, num_scc, acc)
        } else if get_at(on_st, to_u64(v)) == 1 {
            lu = get_at(low, to_u64(u))
            low2 = if dv < lu { set_at(low, to_u64(u), dv) } else { low }
            dfs_iter(adj, disc, low2, on_st, comp, tstack, cnode, cedge2, csp, tsp, timer, num_scc, acc)
        } else {
            dfs_iter(adj, disc, low, on_st, comp, tstack, cnode, cedge2, csp, tsp, timer, num_scc, acc)
        }
    } else {
        lu = get_at(low, to_u64(u))
        du = get_at(disc, to_u64(u))
        (on2, comp2, tsp2, ns2, acc2) = if lu == du {
            (o, c, tp, sz) = pop_scc(u, num_scc, tstack, on_st, comp, tsp, 0)
            (o, c, tp, num_scc + 1, (acc * 17 + sz * 13 + num_scc) % mod_val)
        } else {
            (on_st, comp, tsp, num_scc, acc)
        }
        low2 = if csp >= 2 {
            par = get_at(cnode, to_u64(csp - 2))
            lp = get_at(low, to_u64(par))
            if lu < lp { set_at(low, to_u64(par), lu) } else { low }
        } else {
            low
        }
        dfs_iter(adj, disc, low2, on2, comp2, tstack, cnode, cedge, csp - 1, tsp2, timer, ns2, acc2)
    }
}

run_tarjan : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), I32, I32, I32, I32 -> (List(I32), I32, I32)
run_tarjan = |i, n, adj, disc, low, on_st, comp, tstack, cnode, cedge, tsp, timer, num_scc, acc| if i >= n {
    (comp, num_scc, acc)
} else if get_at(disc, to_u64(i)) >= 0 {
    run_tarjan(i + 1, n, adj, disc, low, on_st, comp, tstack, cnode, cedge, tsp, timer, num_scc, acc)
} else {
    d1 = set_at(disc, to_u64(i), timer)
    l1 = set_at(low, to_u64(i), timer)
    o1 = set_at(on_st, to_u64(i), 1)
    ts1 = set_at(tstack, to_u64(tsp), i)
    cn1 = set_at(cnode, 0, i)
    ce1 = set_at(cedge, 0, 0)
    (d2, l2, o2, c2, ts2, cn2, ce2, tsp2, tm2, ns2, a2) = dfs_iter(adj, d1, l1, o1, comp, ts1, cn1, ce1, 1, tsp + 1, timer + 1, num_scc, acc)
    run_tarjan(i + 1, n, adj, d2, l2, o2, c2, ts2, cn2, ce2, tsp2, tm2, ns2, a2)
}

count_cond_edges : I32, I32, List(I32), List(I32), I32 -> I32
count_cond_edges = |i, n, adj, comp, cnt| if i >= n {
    cnt
} else {
    u = i // 3
    v = get_at(adj, to_u64(i))
    c2 = if get_at(comp, to_u64(u)) != get_at(comp, to_u64(v)) { cnt + 1 } else { cnt }
    count_cond_edges(i + 1, n, adj, comp, c2)
}

main! = || {
    adj = build_adj(0, 144, List.with_capacity(144))
    disc = init_list(0, 48, -1, List.with_capacity(48))
    low = init_list(0, 48, 0, List.with_capacity(48))
    on_st = init_list(0, 48, 0, List.with_capacity(48))
    comp = init_list(0, 48, -1, List.with_capacity(48))
    tstack = init_list(0, 48, 0, List.with_capacity(48))
    cnode = init_list(0, 48, 0, List.with_capacity(48))
    cedge = init_list(0, 48, 0, List.with_capacity(48))
    (comp2, num_scc, acc) = run_tarjan(0, 48, adj, disc, low, on_st, comp, tstack, cnode, cedge, 0, 0, 0, 19)
    ce = count_cond_edges(0, 144, adj, comp2, 0)
    (acc + num_scc * 131 + ce * 17) % mod_val
}
