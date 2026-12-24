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

reset_buf : List(I32), I32, I32 -> List(I32)
reset_buf = |buf, i, n|
    if i >= n { buf } else { reset_buf(set_i(buf, i.to_u64_wrap(), 0), i + 1, n) }

# Base odd-only sieve up to 256 (128 odd numbers: 1, 3, 5, ..., 255)
mark_small : List(I32), I32, I32 -> List(I32)
mark_small = |flags, idx, step|
    if idx >= 128 { flags } else { mark_small(set_i(flags, idx.to_u64_wrap(), 1), idx + step, step) }

sieve_small : List(I32), I32 -> List(I32)
sieve_small = |flags, i|
    if i >= 16 {
        flags
    } else if get_i(flags, i.to_u64_wrap()) == 0 {
        p = 2 * i + 1
        start_idx = (p * p - 1) // 2
        sieve_small(mark_small(flags, start_idx, p), i + 1)
    } else {
        sieve_small(flags, i + 1)
    }

collect_small : List(I32), I32, List(I32) -> List(I32)
collect_small = |flags, i, primes|
    if i >= 128 {
        primes
    } else if get_i(flags, i.to_u64_wrap()) == 0 {
        collect_small(flags, i + 1, List.append(primes, 2 * i + 1))
    } else {
        collect_small(flags, i + 1, primes)
    }

mark_seg : List(I32), I32, I32, I32 -> List(I32)
mark_seg = |seg, idx, step, seg_len|
    if idx >= seg_len { seg } else { mark_seg(set_i(seg, idx.to_u64_wrap(), 1), idx + step, step, seg_len) }

apply_primes : List(I32), List(I32), U64, I32, I32 -> List(I32)
apply_primes = |seg, primes, pi, lo_odd, seg_len|
    if pi >= List.len(primes) {
        seg
    } else {
        p = get_i(primes, pi)
        p2 = p * p
        rem = lo_odd % p
        first_m = if rem == 0 { lo_odd } else { lo_odd + (p - rem) }
        first_odd = if first_m % 2 == 0 { first_m + p } else { first_m }
        start_val = if first_odd < p2 { p2 } else { first_odd }
        start_idx = (start_val - lo_odd) // 2
        seg2 = mark_seg(seg, start_idx, p, seg_len)
        apply_primes(seg2, primes, pi + 1, lo_odd, seg_len)
    }

scan_seg : List(I32), I32, I32, I32, I32, I32, I32 -> (I32, I32, I32)
scan_seg = |seg, i, seg_len, lo_odd, count, prev_p, acc|
    if i >= seg_len {
        (count, prev_p, acc)
    } else if get_i(seg, i.to_u64_wrap()) == 0 {
        val = lo_odd + 2 * i
        if val < 3 {
            scan_seg(seg, i + 1, seg_len, lo_odd, count, prev_p, acc)
        } else {
            gap = val - prev_p
            next_acc = norm_mod(acc * 31 + gap * 17 + val % 97)
            scan_seg(seg, i + 1, seg_len, lo_odd, count + 1, val, next_acc)
        }
    } else {
        scan_seg(seg, i + 1, seg_len, lo_odd, count, prev_p, acc)
    }

# 32 segments x 1024 odd numbers = 65,536 upper bound
run_segments : List(I32), List(I32), I32, I32, I32, I32 -> I32
run_segments = |primes, seg, s, count, prev_p, acc|
    if s >= 32 {
        norm_mod(acc + count * 131)
    } else {
        lo_odd = s * 2048 + 1
        seg0 = reset_buf(seg, 0, 1024)
        seg1 = apply_primes(seg0, primes, 0, lo_odd, 1024)
        (c2, pp2, acc2) = scan_seg(seg1, 0, 1024, lo_odd, count, prev_p, acc)
        run_segments(primes, seg1, s + 1, c2, pp2, acc2)
    }

main! = || {
    small_flags = sieve_small(set_i(make_zeros(128, []), 0, 1), 1)
    primes = collect_small(small_flags, 1, [])
    seg = make_zeros(1024, [])
    # Start with prime 2 counted
    run_segments(primes, seg, 0, 1, 2, 13)
}
