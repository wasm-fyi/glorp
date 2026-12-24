app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Generate structured telemetry byte buffer with repeating frames & headers
gen_telemetry : U64, U64, I32, List(I32) -> List(I32)
gen_telemetry = |i, n, seed, buf|
    if i >= n {
        buf
    } else {
        ns = (seed * 73 + 37) % 997
        slot = i % 16
        b = if slot < 4 {
            # Repeating 4-byte sync header
            170 + U64.to_i32_wrap(slot) * 11
        } else if slot < 10 {
            # Slowly varying payload
            ((U64.to_i32_wrap(i // 32) * 7 + U64.to_i32_wrap(slot)) * 13) % 256
        } else {
            ns % 256
        }
        gen_telemetry(i + 1, n, ns, List.append(buf, b))
    }

# Measure match length between buf[pos..] and buf[cand..] up to max_len=15
match_len : U64, U64, U64, U64, List(I32), U64 -> U64
match_len = |k, pos, cand, n, buf, max_k|
    if k >= max_k or pos + k >= n {
        k
    } else if get_i(buf, pos + k) == get_i(buf, cand + k) {
        match_len(k + 1, pos, cand, n, buf, max_k)
    } else {
        k
    }

# Search sliding window [pos - win .. pos) for greedy longest match
find_best : U64, U64, U64, List(I32), U64, U64 -> (U64, U64)
find_best = |cand, pos, n, buf, best_dist, best_len|
    if cand >= pos {
        (best_dist, best_len)
    } else {
        ml = match_len(0, pos, cand, n, buf, 15)
        if ml > best_len {
            find_best(cand + 1, pos, n, buf, pos - cand, ml)
        } else {
            find_best(cand + 1, pos, n, buf, best_dist, best_len)
        }
    }

# LZSS compress pass emitting literal or (dist, len) match tokens into checksum
lzss_compress : U64, U64, List(I32), I32 -> I32
lzss_compress = |pos, n, buf, acc|
    if pos >= n {
        acc
    } else {
        win_start = if pos > 48 { pos - 48 } else { 0 }
        (dist, len) = find_best(win_start, pos, n, buf, 0, 0)
        if len >= 3 {
            tok = U64.to_i32_wrap(dist) * 16 + U64.to_i32_wrap(len) + 512
            lzss_compress(pos + len, n, buf, (acc * 31 + tok) % 16777213)
        } else {
            lit = get_i(buf, pos)
            lzss_compress(pos + 1, n, buf, (acc * 31 + lit + 1) % 16777213)
        }
    }

main! = || {
    buf = gen_telemetry(0, 320, 53, [])
    lzss_compress(0, 320, buf, 29) % 16777213
}
