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

hash_key : I32 -> I32
hash_key = |x| {
    h1 = (I32.to_i64(x) * 2654435761 + 1013904223) % 2147483647
    h2 = if h1 < 0 { -h1 } else { h1 }
    I64.to_i32_wrap(h2)
}

insert_shift : I32, I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
insert_shift = |j, key, shard, keys, shards| if j < 0 {
    (set_at(keys, 0, key), set_at(shards, 0, shard))
} else {
    kj = get_at(keys, to_u64(j))
    if kj > key {
        sj = get_at(shards, to_u64(j))
        keys2 = set_at(keys, to_u64(j + 1), kj)
        shards2 = set_at(shards, to_u64(j + 1), sj)
        insert_shift(j - 1, key, shard, keys2, shards2)
    } else {
        (set_at(keys, to_u64(j + 1), key), set_at(shards, to_u64(j + 1), shard))
    }
}

build_ring : I32, I32, List(I32), List(I32) -> (List(I32), List(I32))
build_ring = |i, n, keys, shards| if i >= n {
    (keys, shards)
} else {
    shard = i % 16
    vnode = i // 16
    k = hash_key(shard * 997 + vnode * 7919 + 13)
    keys2 = List.append(keys, 0)
    shards2 = List.append(shards, 0)
    (keys3, shards3) = insert_shift(i - 1, k, shard, keys2, shards2)
    build_ring(i + 1, n, keys3, shards3)
}

bsearch_ring : List(I32), I32, I32, I32 -> I32
bsearch_ring = |keys, lo, hi, target| if lo >= hi {
    lo
} else {
    mid = lo + ((hi - lo) // 2)
    if get_at(keys, to_u64(mid)) < target {
        bsearch_ring(keys, mid + 1, hi, target)
    } else {
        bsearch_ring(keys, lo, mid, target)
    }
}

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

route_requests : I32, I32, List(I32), List(I32), List(I32), I32 -> (List(I32), I32)
route_requests = |i, n, keys, shards, counts, acc| if i >= n {
    (counts, acc)
} else {
    h = hash_key(i * 48271 + 97)
    pos = bsearch_ring(keys, 0, 64, h)
    idx = if pos >= 64 { 0 } else { pos }
    shard = get_at(shards, to_u64(idx))
    c = get_at(counts, to_u64(shard))
    counts2 = set_at(counts, to_u64(shard), c + 1)
    acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 37 + I32.to_i64(shard * 19 + idx)) % I32.to_i64(mod_val))
    route_requests(i + 1, n, keys, shards, counts2, acc2)
}

fold_counts : U64, U64, List(I32), I32 -> I32
fold_counts = |i, n, counts, acc| if i >= n {
    acc
} else {
    c = get_at(counts, i)
    fold_counts(i + 1, n, counts, (acc + c * (I64.to_i32_wrap(U64.to_i64_wrap(i)) + 1)) % mod_val)
}

main! = || {
    (keys, shards) = build_ring(0, 64, List.with_capacity(64), List.with_capacity(64))
    counts = init_zeros(0, 16, List.with_capacity(16))
    (counts2, acc) = route_requests(0, 400, keys, shards, counts, 23)
    (acc + fold_counts(0, 16, counts2, 0)) % mod_val
}
