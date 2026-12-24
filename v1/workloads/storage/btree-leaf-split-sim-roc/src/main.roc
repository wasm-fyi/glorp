app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : I32, List(I32) -> List(I32)
make_zeros = |n, xs|
    if n <= 0 { xs } else { make_zeros(n - 1, List.append(xs, 0)) }

# B-tree leaf pool: max 64 leaf pages, each holds up to 8 sorted keys (512 ints total)
# counts[p] = number of keys in leaf p; seps[p] = min key in leaf p (for p > 0)
find_leaf : List(I32), I32, I32, I32 -> I32
find_leaf = |seps, num_leaves, key, p|
    if p + 1 >= num_leaves {
        p
    } else if key < get_i(seps, (p + 1).to_u64_wrap()) {
        p
    } else {
        find_leaf(seps, num_leaves, key, p + 1)
    }

# Insert key into sorted slice [base..base+cnt)
insert_sorted_shift : List(I32), I32, I32, I32 -> List(I32)
insert_sorted_shift = |pages, base, j, key|
    if j < 0 {
        set_i(pages, base.to_u64_wrap(), key)
    } else {
        v = get_i(pages, (base + j).to_u64_wrap())
        if v > key {
            insert_sorted_shift(set_i(pages, (base + j + 1).to_u64_wrap(), v), base, j - 1, key)
        } else {
            set_i(pages, (base + j + 1).to_u64_wrap(), key)
        }
    }

# Copy upper 4 keys from page p to page new_p
copy_upper_half : List(I32), I32, I32, I32 -> List(I32)
copy_upper_half = |pages, src_base, dst_base, i|
    if i >= 4 {
        pages
    } else {
        v = get_i(pages, (src_base + 4 + i).to_u64_wrap())
        p1 = set_i(pages, (dst_base + i).to_u64_wrap(), v)
        p2 = set_i(p1, (src_base + 4 + i).to_u64_wrap(), 0)
        copy_upper_half(p2, src_base, dst_base, i + 1)
    }

# Shift page metadata (counts, seps) and page contents right by 1 to insert split sibling at p+1
shift_pages_right : List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), List(I32))
shift_pages_right = |pages, counts, seps, idx, stop_p|
    if idx <= stop_p {
        (pages, counts, seps)
    } else {
        p2 = copy_page_slots(pages, (idx - 1) * 8, idx * 8, 0)
        c2 = set_i(counts, idx.to_u64_wrap(), get_i(counts, (idx - 1).to_u64_wrap()))
        s2 = set_i(seps, idx.to_u64_wrap(), get_i(seps, (idx - 1).to_u64_wrap()))
        shift_pages_right(p2, c2, s2, idx - 1, stop_p)
    }

copy_page_slots : List(I32), I32, I32, I32 -> List(I32)
copy_page_slots = |pages, src_base, dst_base, i|
    if i >= 8 {
        pages
    } else {
        v = get_i(pages, (src_base + i).to_u64_wrap())
        copy_page_slots(set_i(pages, (dst_base + i).to_u64_wrap(), v), src_base, dst_base, i + 1)
    }

insert_key : List(I32), List(I32), List(I32), I32, I32, I32 -> (List(I32), List(I32), List(I32), I32, I32)
insert_key = |pages, counts, seps, num_leaves, splits, key| {
    p = find_leaf(seps, num_leaves, key, 0)
    cnt = get_i(counts, p.to_u64_wrap())
    if cnt >= 8 and num_leaves < 64 {
        # Midpoint split leaf p -> (p, p+1)
        (pages1, counts1, seps1) = shift_pages_right(pages, counts, seps, num_leaves, p + 1)
        pages2 = copy_upper_half(pages1, p * 8, (p + 1) * 8, 0)
        counts2 = set_i(set_i(counts1, p.to_u64_wrap(), 4), (p + 1).to_u64_wrap(), 4)
        sep_key = get_i(pages2, ((p + 1) * 8).to_u64_wrap())
        seps2 = set_i(seps1, (p + 1).to_u64_wrap(), sep_key)
        target_p = if key < sep_key { p } else { p + 1 }
        pages3 = insert_sorted_shift(pages2, target_p * 8, 3, key)
        counts3 = set_i(counts2, target_p.to_u64_wrap(), 5)
        seps3 = set_i(seps2, target_p.to_u64_wrap(), get_i(pages3, (target_p * 8).to_u64_wrap()))
        (pages3, counts3, seps3, num_leaves + 1, splits + 1)
    } else if cnt < 8 {
        pages1 = insert_sorted_shift(pages, p * 8, cnt - 1, key)
        counts1 = set_i(counts, p.to_u64_wrap(), cnt + 1)
        seps1 = set_i(seps, p.to_u64_wrap(), get_i(pages1, (p * 8).to_u64_wrap()))
        (pages1, counts1, seps1, num_leaves, splits)
    } else {
        (pages, counts, seps, num_leaves, splits)
    }
}

run_inserts : List(I32), List(I32), List(I32), I32, I32, I32 -> (List(I32), List(I32), List(I32), I32, I32)
run_inserts = |pages, counts, seps, num_leaves, splits, i|
    if i >= 260 {
        (pages, counts, seps, num_leaves, splits)
    } else {
        # First 100 sorted keys, then 160 scrambled keys
        key = if i < 100 { i * 7 + 10 } else { ((i * 197 + 53) % 1000) + 1 }
        (p2, c2, s2, nl2, sp2) = insert_key(pages, counts, seps, num_leaves, splits, key)
        run_inserts(p2, c2, s2, nl2, sp2, i + 1)
    }

hash_leaves : List(I32), List(I32), I32, I32, I32 -> I32
hash_leaves = |pages, counts, p, num_leaves, acc|
    if p >= num_leaves {
        acc
    } else {
        cnt = get_i(counts, p.to_u64_wrap())
        first_k = get_i(pages, (p * 8).to_u64_wrap())
        last_k = if cnt > 0 { get_i(pages, (p * 8 + cnt - 1).to_u64_wrap()) } else { 0 }
        hash_leaves(pages, counts, p + 1, num_leaves, norm_mod(acc * 31 + cnt * 13 + first_k + last_k * 3))
    }

main! = || {
    pages0 = make_zeros(512, [])
    counts0 = make_zeros(64, [])
    seps0 = make_zeros(64, [])
    (pages, counts, _seps, num_leaves, splits) = run_inserts(pages0, counts0, seps0, 1, 0, 0)
    hash_leaves(pages, counts, 0, num_leaves, norm_mod(num_leaves * 97 + splits * 17 + 107))
}
