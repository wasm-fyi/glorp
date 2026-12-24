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

# Open-addressed hash table of 128 slots packed in flat List(I32) of size 384:
# [0..128)   = key (-1 = empty)
# [128..256) = group_id
# [256..384) = weight
init_ht : U64, List(I32) -> List(I32)
init_ht = |i, xs|
    if i >= 384 {
        xs
    } else if i < 128 {
        init_ht(i + 1, List.append(xs, -1))
    } else {
        init_ht(i + 1, List.append(xs, 0))
    }

hash_key : I32 -> U64
hash_key = |k| I32.to_u64_wrap((k * 2654435) % 128)

insert_probe : U64, U64, I32, I32, I32, List(I32) -> List(I32)
insert_probe = |slot, steps, key, gid, wt, ht|
    if steps >= 128 {
        ht
    } else {
        cur = get_i(ht, slot)
        if cur == -1 or cur == key {
            h1 = set_i(ht, slot, key)
            h2 = set_i(h1, 128 + slot, gid)
            set_i(h2, 256 + slot, wt)
        } else {
            insert_probe((slot + 1) % 128, steps + 1, key, gid, wt, ht)
        }
    }

build_dim : I32, I32, List(I32) -> List(I32)
build_dim = |i, seed, ht|
    if i >= 80 {
        ht
    } else {
        ns = (seed * 73 + 41) % 4093
        key = (ns % 300) + 1
        gid = ns % 16
        wt = (i % 9) + 1
        build_dim(i + 1, ns, insert_probe(hash_key(key), 0, key, gid, wt, ht))
    }

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Probe hash table for key; returns slot or 128 if not found
find_slot : U64, U64, I32, List(I32) -> U64
find_slot = |slot, steps, key, ht|
    if steps >= 128 {
        128
    } else {
        cur = get_i(ht, slot)
        if cur == -1 {
            128
        } else if cur == key {
            slot
        } else {
            find_slot((slot + 1) % 128, steps + 1, key, ht)
        }
    }

# Probe fact stream and accumulate grouped sums into groups[0..16)
probe_facts : I32, I32, List(I32), List(I32) -> List(I32)
probe_facts = |i, seed, ht, groups|
    if i >= 600 {
        groups
    } else {
        ns = (seed * 137 + 29) % 4093
        key = (ns % 300) + 1
        qty = (ns % 25) + 1
        slot = find_slot(hash_key(key), 0, key, ht)
        if slot < 128 {
            gid = I32.to_u64_wrap(get_i(ht, 128 + slot))
            wt = get_i(ht, 256 + slot)
            old = get_i(groups, gid)
            probe_facts(i + 1, ns, ht, set_i(groups, gid, (old + qty * wt) % 16777213))
        } else {
            probe_facts(i + 1, ns, ht, groups)
        }
    }

fold_groups : U64, List(I32), I32 -> I32
fold_groups = |i, groups, acc|
    if i >= 16 {
        acc
    } else {
        fold_groups(i + 1, groups, (acc * 31 + get_i(groups, i)) % 16777213)
    }

main! = || {
    ht = build_dim(0, 19, init_ht(0, []))
    groups = probe_facts(0, 53, ht, zeros(0, 16, []))
    fold_groups(0, groups, 29) % 16777213
}
