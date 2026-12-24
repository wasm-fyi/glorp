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

clamp_u8 : I32 -> I32
clamp_u8 = |v| if v < 0 { 0 } else if v > 255 { 255 } else { v }

# Build 16x16 luma plane (256 samples)
build_y_plane : I32, I32, List(I32) -> List(I32)
build_y_plane = |i, seed, xs|
    if i >= 256 {
        xs
    } else {
        y = 16 + ((seed * 13 + i * 19 + (i // 16) * 29) % 220)
        build_y_plane(i + 1, seed, List.append(xs, y))
    }

# Build 8x8 chroma plane (64 samples, 4:2:0 subsampled)
build_c_plane : I32, I32, List(I32) -> List(I32)
build_c_plane = |i, seed, xs|
    if i >= 64 {
        xs
    } else {
        c = 16 + ((seed * 23 + i * 41 + (i // 8) * 17) % 224)
        build_c_plane(i + 1, seed, List.append(xs, c))
    }

# Integer BT.601 YUV420 -> packed RGB8 conversion over 16x16 block
convert_pixels : List(I32), List(I32), List(I32), I32, I32 -> I32
convert_pixels = |yp, up, vp, i, acc|
    if i >= 256 {
        acc
    } else {
        row = i // 16
        col = i % 16
        ci = ((row // 2) * 8 + (col // 2)).to_u64_wrap()
        y_val = get_i(yp, i.to_u64_wrap())
        u_val = get_i(up, ci)
        v_val = get_i(vp, ci)

        c = y_val - 16
        d = u_val - 128
        e = v_val - 128

        r = clamp_u8((298 * c + 409 * e + 128) // 256)
        g = clamp_u8((298 * c - 100 * d - 208 * e + 128) // 256)
        b = clamp_u8((298 * c + 516 * d + 128) // 256)
        rgb = r * 65536 + g * 256 + b
        convert_pixels(yp, up, vp, i + 1, norm_mod(acc * 31 + (rgb % 65536) + r))
    }

run_frames : I32, I32 -> I32
run_frames = |f, acc|
    if f >= 16 {
        acc
    } else {
        yp = build_y_plane(0, 17 + f * 31, [])
        up = build_c_plane(0, 53 + f * 19, [])
        vp = build_c_plane(0, 89 + f * 29, [])
        acc2 = convert_pixels(yp, up, vp, 0, acc)
        run_frames(f + 1, acc2)
    }

main! = || run_frames(0, 173)
