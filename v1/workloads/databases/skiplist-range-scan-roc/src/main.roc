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

# Array-backed 4-level skip list with max 80 nodes (node 0 is sentinel head)
# Packed into flat List(I32) of size 80 * 6 = 480:
# node u occupies [u*6 + 0]=key, [u*6 + 1]=val, [u*6 + 2..5]=next pointers for levels 0..3 (-1 = nil)
init_sl : U64, List(I32) -> List(I32)
init_sl = |i, xs|
    if i >= 480 {
        xs
    } else {
        v = if i == 0 { -1000000 } else if (i % 6) >= 2 { -1 } else { 0 }
        init_sl(i + 1, List.append(xs, v))
    }

# Walk forward at level lvl while next node's key < target
walk_lvl : U64, U64, I32, List(I32) -> U64
walk_lvl = |cur, lvl, key, sl| {
    nxt = get_i(sl, cur * 6 + 2 + lvl)
    if nxt < 0 {
        cur
    } else {
        nu = I32.to_u64_wrap(nxt)
        if get_i(sl, nu * 6) < key {
            walk_lvl(nu, lvl, key, sl)
        } else {
            cur
        }
    }
}

# Insert node_id with key, val, height in 1..4 by descending from level 3 to 0
insert_desc : U64, U64, U64, U64, I32, List(I32) -> List(I32)
insert_desc = |lvl, cur, node_id, height, key, sl| {
    pred = walk_lvl(cur, lvl, key, sl)
    sl1 = if lvl < height {
        old_next = get_i(sl, pred * 6 + 2 + lvl)
        s1 = set_i(sl, node_id * 6 + 2 + lvl, old_next)
        set_i(s1, pred * 6 + 2 + lvl, U64.to_i32_wrap(node_id))
    } else {
        sl
    }
    if lvl == 0 {
        sl1
    } else {
        insert_desc(lvl - 1, pred, node_id, height, key, sl1)
    }
}

populate : U64, I32, List(I32) -> List(I32)
populate = |id, seed, sl|
    if id >= 75 {
        sl
    } else {
        ns = (seed * 173 + 61) % 2003
        key = (ns * 7) % 1000
        val = (ns % 97) + 1
        # Geometric level distribution: 1..4
        h = if (ns % 8) == 0 { 4 } else if (ns % 4) == 0 { 3 } else if (ns % 2) == 0 { 2 } else { 1 }
        sl1 = set_i(set_i(sl, id * 6, key), id * 6 + 1, val)
        sl2 = insert_desc(3, 0, id, h, key, sl1)
        populate(id + 1, ns, sl2)
    }

# Seek first node with key >= lo using multi-level skip pointers
seek_ge : U64, U64, I32, List(I32) -> I32
seek_ge = |lvl, cur, lo, sl| {
    pred = walk_lvl(cur, lvl, lo, sl)
    if lvl == 0 {
        get_i(sl, pred * 6 + 2)
    } else {
        seek_ge(lvl - 1, pred, lo, sl)
    }
}

# Sum values along level-0 chain while key <= hi
sum_range : I32, I32, List(I32), I32 -> I32
sum_range = |node, hi, sl, acc|
    if node < 0 {
        acc
    } else {
        u = I32.to_u64_wrap(node)
        k = get_i(sl, u * 6)
        if k > hi {
            acc
        } else {
            v = get_i(sl, u * 6 + 1)
            nxt = get_i(sl, u * 6 + 2)
            sum_range(nxt, hi, sl, (acc + v) % 16777213)
        }
    }

run_scans : I32, List(I32), I32 -> I32
run_scans = |q, sl, acc|
    if q >= 40 {
        acc
    } else {
        lo = (q * 23) % 850
        hi = lo + 120 + (q % 50)
        start = seek_ge(3, 0, lo, sl)
        s = sum_range(start, hi, sl, 0)
        run_scans(q + 1, sl, (acc * 31 + s + 1) % 16777213)
    }

main! = || {
    sl = populate(1, 47, init_sl(0, []))
    run_scans(0, sl, 19) % 16777213
}
