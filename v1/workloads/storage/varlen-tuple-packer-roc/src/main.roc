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

# 4 KiB (4096 bytes) slotted page with up to 64 slots
# Each slot tracks offset (offs[i]), length (lens[i]), and payload tag (tags[i]); lens[i] == 0 means deleted
compact_slots : List(I32), List(I32), I32, I32, I32 -> (List(I32), I32)
compact_slots = |offs, lens, i, n_slots, free_end|
    if i >= n_slots {
        (offs, free_end)
    } else {
        len = get_i(lens, i.to_u64_wrap())
        if len > 0 {
            new_off = free_end - len
            compact_slots(set_i(offs, i.to_u64_wrap(), new_off), lens, i + 1, n_slots, new_off)
        } else {
            compact_slots(set_i(offs, i.to_u64_wrap(), 0), lens, i + 1, n_slots, free_end)
        }
    }

find_dead_slot : List(I32), I32, I32 -> I32
find_dead_slot = |lens, i, n_slots|
    if i >= n_slots {
        -1
    } else if get_i(lens, i.to_u64_wrap()) == 0 {
        i
    } else {
        find_dead_slot(lens, i + 1, n_slots)
    }

sim_page : List(I32), List(I32), List(I32), I32, I32, I32, I32, I32 -> (List(I32), List(I32), List(I32), I32, I32)
sim_page = |offs, lens, tags, n_slots, free_end, compactions, step, seed|
    if step >= 180 {
        (offs, lens, tags, n_slots, compactions)
    } else if step % 3 == 2 and n_slots > 0 {
        # Delete a pseudo-random live slot
        del_idx = ((step * 17 + seed) % n_slots).to_u64_wrap()
        lens2 = set_i(lens, del_idx, 0)
        sim_page(offs, lens2, tags, n_slots, free_end, compactions, step + 1, seed)
    } else {
        # Insert variable-length tuple (32..220 bytes)
        tlen = 32 + ((step * 53 + seed * 19) % 189)
        ttag = (step * 31 + seed) % 1024
        dead = find_dead_slot(lens, 0, n_slots)
        need_dir = if dead >= 0 { n_slots * 8 } else { (n_slots + 1) * 8 }
        avail = free_end - (16 + need_dir)
        (offs1, free_end1, comp1) =
            if avail < tlen {
                (o_c, fe_c) = compact_slots(offs, lens, 0, n_slots, 4096)
                (o_c, fe_c, compactions + 1)
            } else {
                (offs, free_end, compactions)
            }
        avail2 = free_end1 - (16 + need_dir)
        if avail2 >= tlen and (dead >= 0 or n_slots < 64) {
            slot_i = if dead >= 0 { dead } else { n_slots }
            ns2 = if dead >= 0 { n_slots } else { n_slots + 1 }
            new_fe = free_end1 - tlen
            su = slot_i.to_u64_wrap()
            sim_page(
                set_i(offs1, su, new_fe),
                set_i(lens, su, tlen),
                set_i(tags, su, ttag),
                ns2,
                new_fe,
                comp1,
                step + 1,
                seed,
            )
        } else {
            sim_page(offs1, lens, tags, n_slots, free_end1, comp1, step + 1, seed)
        }
    }

hash_page : List(I32), List(I32), List(I32), I32, I32, I32 -> I32
hash_page = |offs, lens, tags, i, n_slots, acc|
    if i >= n_slots {
        acc
    } else {
        iu = i.to_u64_wrap()
        hash_page(offs, lens, tags, i + 1, n_slots, norm_mod(acc * 31 + get_i(offs, iu) + get_i(lens, iu) * 3 + get_i(tags, iu)))
    }

run_pages : I32, I32 -> I32
run_pages = |p, acc|
    if p >= 8 {
        acc
    } else {
        (offs, lens, tags, ns, comps) = sim_page(
            make_zeros(64, []),
            make_zeros(64, []),
            make_zeros(64, []),
            0,
            4096,
            0,
            0,
            41 + p * 29,
        )
        acc2 = hash_page(offs, lens, tags, 0, ns, norm_mod(acc * 17 + comps * 13 + ns))
        run_pages(p + 1, acc2)
    }

main! = || run_pages(0, 131)
