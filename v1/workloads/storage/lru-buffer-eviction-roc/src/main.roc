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

make_filled : I32, I32, List(I32) -> List(I32)
make_filled = |n, val, xs|
    if n <= 0 { xs } else { make_filled(n - 1, val, List.append(xs, val)) }

# Find frame holding page_id, or -1 if absent
find_frame : List(I32), I32, I32 -> I32
find_frame = |pids, i, page_id|
    if i >= 64 {
        -1
    } else if get_i(pids, i.to_u64_wrap()) == page_id {
        i
    } else {
        find_frame(pids, i + 1, page_id)
    }

# Find LRU frame (minimum last_used timestamp)
find_lru : List(I32), I32, I32, I32 -> I32
find_lru = |ts, i, best_i, best_t|
    if i >= 64 {
        best_i
    } else {
        t = get_i(ts, i.to_u64_wrap())
        if t < best_t {
            find_lru(ts, i + 1, i, t)
        } else {
            find_lru(ts, i + 1, best_i, best_t)
        }
    }

# Synthetic Zipfian-like page distribution: 60% hot [0..31], 25% warm [32..95], 15% cold [96..255]
next_page_req : I32 -> (I32, I32)
next_page_req = |rng| {
    r1 = ((rng.to_i64() * 1103515245 + 12345) % 2147483647).to_i32_wrap()
    u = (r1 // 256) % 100
    v = (r1 // 65536) % 1024
    page =
        if u < 60 { v % 32 }
        else if u < 85 { 32 + (v % 64) }
        else { 96 + (v % 160) }
    (page, r1)
}

sim_lru : List(I32), List(I32), I32, I32, I32, I32, I32 -> (List(I32), I32, I32, I32)
sim_lru = |pids, ts, step, rng, hits, misses, evicts|
    if step >= 512 {
        (pids, hits, misses, evicts)
    } else {
        (page, rng2) = next_page_req(rng)
        f = find_frame(pids, 0, page)
        if f >= 0 {
            ts2 = set_i(ts, f.to_u64_wrap(), step + 1)
            sim_lru(pids, ts2, step + 1, rng2, hits + 1, misses, evicts)
        } else {
            victim = find_lru(ts, 0, 0, 1000000)
            was_occ = get_i(pids, victim.to_u64_wrap()) >= 0
            pids2 = set_i(pids, victim.to_u64_wrap(), page)
            ts2 = set_i(ts, victim.to_u64_wrap(), step + 1)
            ev2 = if was_occ { evicts + 1 } else { evicts }
            sim_lru(pids2, ts2, step + 1, rng2, hits, misses + 1, ev2)
        }
    }

hash_frames : List(I32), I32, I32 -> I32
hash_frames = |pids, i, acc|
    if i >= 64 { acc } else { hash_frames(pids, i + 1, norm_mod(acc * 31 + get_i(pids, i.to_u64_wrap()) + 2)) }

main! = || {
    pids0 = make_filled(64, -1, [])
    ts0 = make_filled(64, 0, [])
    (pids, hits, misses, evicts) = sim_lru(pids0, ts0, 0, 98765, 0, 0, 0)
    hash_frames(pids, 0, norm_mod(hits * 131 + misses * 17 + evicts * 7 + 113))
}
