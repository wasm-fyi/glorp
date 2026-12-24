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

abs_i : I32 -> I32
abs_i = |x| if x < 0 { -x } else { x }

build_vec8 : I32, I32, List(I32) -> List(I32)
build_vec8 = |i, seed, xs|
    if i >= 8 {
        xs
    } else {
        v = 32 + ((seed * 29 + i * 19) % 192)
        build_vec8(i + 1, seed, List.append(xs, v))
    }

build_block8x8 : I32, I32, List(I32) -> List(I32)
build_block8x8 = |i, seed, xs|
    if i >= 64 {
        xs
    } else {
        y = i // 8
        x = i % 8
        v = 32 + ((seed * 17 + x * 11 + y * 13 + ((x * y) % 23)) % 192)
        build_block8x8(i + 1, seed, List.append(xs, v))
    }

sum8 : List(I32), I32, I32 -> I32
sum8 = |xs, i, acc|
    if i >= 8 { acc } else { sum8(xs, i + 1, acc + get_i(xs, i.to_u64_wrap())) }

# Evaluate all 4 intra-prediction modes (DC, Horizontal, Vertical, Planar) SAD residuals
eval_modes : List(I32), List(I32), List(I32), I32, I32, I32, I32, I32, I32 -> (I32, I32, I32, I32)
eval_modes = |blk, top, left, dc_val, i, sad_dc, sad_h, sad_v, sad_p|
    if i >= 64 {
        (sad_dc, sad_h, sad_v, sad_p)
    } else {
        y = i // 8
        x = i % 8
        orig = get_i(blk, i.to_u64_wrap())
        t_x = get_i(top, x.to_u64_wrap())
        l_y = get_i(left, y.to_u64_wrap())
        t_r = get_i(top, 7)
        l_b = get_i(left, 7)

        # HEVC-style bilinear planar predictor
        pred_h = (7 - x) * l_y + (x + 1) * t_r
        pred_v = (7 - y) * t_x + (y + 1) * l_b
        pred_planar = (pred_h + pred_v + 8) // 16

        eval_modes(
            blk, top, left, dc_val, i + 1,
            sad_dc + abs_i(orig - dc_val),
            sad_h + abs_i(orig - l_y),
            sad_v + abs_i(orig - t_x),
            sad_p + abs_i(orig - pred_planar),
        )
    }

best_mode : I32, I32, I32, I32 -> (I32, I32)
best_mode = |s0, s1, s2, s3| {
    (m1, b1) = if s1 < s0 { (1, s1) } else { (0, s0) }
    (m2, b2) = if s2 < b1 { (2, s2) } else { (m1, b1) }
    if s3 < b2 { (3, s3) } else { (m2, b2) }
}

run_blocks : I32, I32 -> I32
run_blocks = |b, acc|
    if b >= 24 {
        acc
    } else {
        top = build_vec8(0, 19 + b * 23, [])
        left = build_vec8(0, 41 + b * 37, [])
        blk = build_block8x8(0, 73 + b * 17, [])
        dc_val = (sum8(top, 0, 0) + sum8(left, 0, 0) + 8) // 16
        (s_dc, s_h, s_v, s_p) = eval_modes(blk, top, left, dc_val, 0, 0, 0, 0, 0)
        (mode, min_sad) = best_mode(s_dc, s_h, s_v, s_p)
        next = norm_mod(acc * 31 + mode * 1009 + min_sad + (s_dc + s_h + s_v + s_p) % 4096)
        run_blocks(b + 1, next)
    }

main! = || run_blocks(0, 179)
