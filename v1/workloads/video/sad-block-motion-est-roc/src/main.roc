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

# Build 32x32 synthetic luma reference frame (1024 pixels)
build_ref : I32, List(I32) -> List(I32)
build_ref = |i, xs|
    if i >= 1024 {
        xs
    } else {
        y = i // 32
        x = i % 32
        pix = (x * 7 + y * 11 + ((x * y) % 53) * 3) % 256
        build_ref(i + 1, List.append(xs, pix))
    }

# Build 8x8 current block sampled from shifted reference + small noise
build_cur_blk : List(I32), I32, I32, I32, I32, I32, List(I32) -> List(I32)
build_cur_blk = |ref_f, ox, oy, true_dx, true_dy, i, xs|
    if i >= 64 {
        xs
    } else {
        by = i // 8
        bx = i % 8
        rx = ox + bx + true_dx
        ry = oy + by + true_dy
        base = get_i(ref_f, (ry * 32 + rx).to_u64_wrap())
        noise = ((i * 13 + ox * 5 + oy * 3) % 9) - 4
        v = base + noise
        vc = if v < 0 { 0 } else if v > 255 { 255 } else { v }
        build_cur_blk(ref_f, ox, oy, true_dx, true_dy, i + 1, List.append(xs, vc))
    }

# Compute 8x8 Sum of Absolute Differences (SAD)
sad8x8 : List(I32), List(I32), I32, I32, I32, I32 -> I32
sad8x8 = |ref_f, blk, rx0, ry0, i, acc|
    if i >= 64 {
        acc
    } else {
        by = i // 8
        bx = i % 8
        rp = get_i(ref_f, ((ry0 + by) * 32 + (rx0 + bx)).to_u64_wrap())
        cp = get_i(blk, i.to_u64_wrap())
        sad8x8(ref_f, blk, rx0, ry0, i + 1, acc + abs_i(rp - cp))
    }

# Full-search +/-7 pixel motion estimation
search_dx : List(I32), List(I32), I32, I32, I32, I32, I32, I32, I32 -> (I32, I32, I32)
search_dx = |ref_f, blk, ox, oy, dy, dx, best_sad, best_dx, best_dy|
    if dx > 7 {
        (best_sad, best_dx, best_dy)
    } else {
        s = sad8x8(ref_f, blk, ox + dx, oy + dy, 0, 0)
        if s < best_sad {
            search_dx(ref_f, blk, ox, oy, dy, dx + 1, s, dx, dy)
        } else {
            search_dx(ref_f, blk, ox, oy, dy, dx + 1, best_sad, best_dx, best_dy)
        }
    }

search_dy : List(I32), List(I32), I32, I32, I32, I32, I32, I32 -> (I32, I32, I32)
search_dy = |ref_f, blk, ox, oy, dy, best_sad, best_dx, best_dy|
    if dy > 7 {
        (best_sad, best_dx, best_dy)
    } else {
        (bs2, bdx2, bdy2) = search_dx(ref_f, blk, ox, oy, dy, -7, best_sad, best_dx, best_dy)
        search_dy(ref_f, blk, ox, oy, dy + 1, bs2, bdx2, bdy2)
    }

run_mbs : List(I32), I32, I32 -> I32
run_mbs = |ref_f, mb, acc|
    if mb >= 9 {
        acc
    } else {
        ox = 8 + (mb % 3) * 4
        oy = 8 + (mb // 3) * 4
        tdx = ((mb * 5 + 2) % 13) - 6
        tdy = ((mb * 7 + 4) % 13) - 6
        blk = build_cur_blk(ref_f, ox, oy, tdx, tdy, 0, [])
        (bsad, bdx, bdy) = search_dy(ref_f, blk, ox, oy, -7, 1000000, 0, 0)
        run_mbs(ref_f, mb + 1, norm_mod(acc * 31 + bsad + (bdx + 8) * 19 + (bdy + 8) * 37))
    }

main! = || {
    ref_f = build_ref(0, [])
    run_mbs(ref_f, 0, 167)
}
