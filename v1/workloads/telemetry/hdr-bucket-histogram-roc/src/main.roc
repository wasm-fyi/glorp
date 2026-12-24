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

# HDR-style logarithmic bucketing: 4 linear sub-buckets per power-of-two octave
# Buckets 0..3: [0..3], bucket b >= 1: 4 sub-buckets of width 2^(b-1)
hdr_index_loop : I32, I32, I32 -> I32
hdr_index_loop = |val, shift, bucket|
    if bucket >= 15 or val < shift * 8 {
        sub = (val - shift * 4) // shift
        sub_c = if sub < 0 { 0 } else if sub > 3 { 3 } else { sub }
        bucket * 4 + sub_c
    } else {
        hdr_index_loop(val, shift * 2, bucket + 1)
    }

hdr_index : I32 -> I32
hdr_index = |val|
    if val < 4 {
        val
    } else {
        hdr_index_loop(val, 1, 1)
    }

# Inverse: approximate upper value of HDR bucket index
pow2 : I32, I32 -> I32
pow2 = |k, acc| if k <= 0 { acc } else { pow2(k - 1, acc * 2) }

hdr_value : I32 -> I32
hdr_value = |idx|
    if idx < 4 {
        idx
    } else {
        b = idx // 4
        sub = idx % 4
        step = pow2(b - 1, 1)
        step * (4 + sub) + step // 2
    }

record_batch : List(I32), I32, I32, I32 -> (List(I32), I32)
record_batch = |hist, i, n, rng|
    if i >= n {
        (hist, rng)
    } else {
        r1 = ((rng.to_i64() * 1103515245 + 12345) % 2147483647).to_i32_wrap()
        u = (r1 // 256) % 1000
        # Multimodal latency distribution (microseconds): fast path, medium, tail spikes
        lat =
            if u < 700 { 20 + ((r1 // 65536) % 80) }
            else if u < 940 { 120 + ((r1 // 65536) % 600) }
            else { 1000 + ((r1 // 65536) % 12000) }
        idx = hdr_index(lat).to_u64_wrap()
        h2 = set_i(hist, idx, get_i(hist, idx) + 1)
        record_batch(h2, i + 1, n, r1)
    }

record_rounds : List(I32), I32, I32 -> List(I32)
record_rounds = |hist, r, rng|
    if r >= 16 {
        hist
    } else {
        (h2, rng2) = record_batch(hist, 0, 128, rng)
        record_rounds(h2, r + 1, rng2)
    }

find_rank : List(I32), I32, I32, I32 -> I32
find_rank = |hist, i, cum, target|
    if i >= 64 {
        hdr_value(63)
    } else {
        nc = cum + get_i(hist, i.to_u64_wrap())
        if nc >= target {
            hdr_value(i)
        } else {
            find_rank(hist, i + 1, nc, target)
        }
    }

hash_hist : List(I32), I32, I32 -> I32
hash_hist = |hist, i, acc|
    if i >= 64 { acc } else { hash_hist(hist, i + 1, norm_mod(acc * 31 + get_i(hist, i.to_u64_wrap()))) }

main! = || {
    hist = record_rounds(make_zeros(64, []), 0, 424242)
    p50 = find_rank(hist, 0, 0, 1024)
    p95 = find_rank(hist, 0, 0, 1946)
    p99 = find_rank(hist, 0, 0, 2028)
    hash_hist(hist, 0, norm_mod(p50 * 7 + p95 * 19 + p99 * 37 + 137))
}
