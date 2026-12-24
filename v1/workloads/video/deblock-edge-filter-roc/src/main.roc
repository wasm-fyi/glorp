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

abs_i : I32 -> I32
abs_i = |x| if x < 0 { -x } else { x }

clamp_i : I32, I32, I32 -> I32
clamp_i = |v, lo, hi| if v < lo { lo } else if v > hi { hi } else { v }

# Build 16x16 luma macroblock with synthetic 4x4 blocking artifacts
build_mb : I32, I32, List(I32) -> List(I32)
build_mb = |i, seed, xs|
    if i >= 256 {
        xs
    } else {
        y = i // 16
        x = i % 16
        bx = x // 4
        by = y // 4
        step_art = ((bx * 17 + by * 23 + seed) % 5) * 9
        base = 80 + step_art + ((x * 5 + y * 7 + seed) % 31)
        build_mb(i + 1, seed, List.append(xs, clamp_i(base, 0, 255)))
    }

# H.264-style 4-tap conditional edge filter on (p1, p0 | q0, q1)
filter_pair : I32, I32, I32, I32, I32, I32, I32 -> (I32, I32, I32, I32)
filter_pair = |p1, p0, q0, q1, alpha, beta, tc0|
    if abs_i(p0 - q0) < alpha and abs_i(p1 - p0) < beta and abs_i(q1 - q0) < beta {
        delta = clamp_i((4 * (q0 - p0) + (p1 - q1) + 4) // 8, -tc0, tc0)
        np0 = clamp_i(p0 + delta, 0, 255)
        nq0 = clamp_i(q0 - delta, 0, 255)
        # Weak inner-tap adjustment
        dp1 = clamp_i((p1 + (p0 + q0 + 1) // 2 - 2 * p1) // 2, -(tc0 // 2), tc0 // 2)
        dq1 = clamp_i((q1 + (p0 + q0 + 1) // 2 - 2 * q1) // 2, -(tc0 // 2), tc0 // 2)
        (clamp_i(p1 + dp1, 0, 255), np0, nq0, clamp_i(q1 + dq1, 0, 255))
    } else {
        (p1, p0, q0, q1)
    }

# Filter vertical 4x4 edges at x = 4, 8, 12 across all 16 rows
filter_v_rows : List(I32), I32, I32 -> List(I32)
filter_v_rows = |mb, x, y|
    if y >= 16 {
        mb
    } else {
        i_p1 = (y * 16 + x - 2).to_u64_wrap()
        i_p0 = (y * 16 + x - 1).to_u64_wrap()
        i_q0 = (y * 16 + x).to_u64_wrap()
        i_q1 = (y * 16 + x + 1).to_u64_wrap()
        bs_tc = if x == 8 { 6 } else { 4 }
        (np1, np0, nq0, nq1) = filter_pair(
            get_i(mb, i_p1), get_i(mb, i_p0), get_i(mb, i_q0), get_i(mb, i_q1),
            28, 16, bs_tc,
        )
        m1 = set_i(set_i(mb, i_p1, np1), i_p0, np0)
        m2 = set_i(set_i(m1, i_q0, nq0), i_q1, nq1)
        filter_v_rows(m2, x, y + 1)
    }

# Filter horizontal 4x4 edges at y = 4, 8, 12 across all 16 cols
filter_h_cols : List(I32), I32, I32 -> List(I32)
filter_h_cols = |mb, y, x|
    if x >= 16 {
        mb
    } else {
        i_p1 = ((y - 2) * 16 + x).to_u64_wrap()
        i_p0 = ((y - 1) * 16 + x).to_u64_wrap()
        i_q0 = (y * 16 + x).to_u64_wrap()
        i_q1 = ((y + 1) * 16 + x).to_u64_wrap()
        bs_tc = if y == 8 { 6 } else { 4 }
        (np1, np0, nq0, nq1) = filter_pair(
            get_i(mb, i_p1), get_i(mb, i_p0), get_i(mb, i_q0), get_i(mb, i_q1),
            28, 16, bs_tc,
        )
        m1 = set_i(set_i(mb, i_p1, np1), i_p0, np0)
        m2 = set_i(set_i(m1, i_q0, nq0), i_q1, nq1)
        filter_h_cols(m2, y, x + 1)
    }

deblock_mb : List(I32) -> List(I32)
deblock_mb = |mb| {
    v1 = filter_v_rows(mb, 4, 0)
    v2 = filter_v_rows(v1, 8, 0)
    v3 = filter_v_rows(v2, 12, 0)
    h1 = filter_h_cols(v3, 4, 0)
    h2 = filter_h_cols(h1, 8, 0)
    filter_h_cols(h2, 12, 0)
}

hash_mb : List(I32), I32, I32 -> I32
hash_mb = |mb, i, acc|
    if i >= 256 { acc } else { hash_mb(mb, i + 1, norm_mod(acc * 31 + get_i(mb, i.to_u64_wrap()))) }

run_mbs : I32, I32 -> I32
run_mbs = |k, acc|
    if k >= 16 {
        acc
    } else {
        mb = deblock_mb(build_mb(0, 11 + k * 29, []))
        run_mbs(k + 1, hash_mb(mb, 0, acc))
    }

main! = || run_mbs(0, 181)
