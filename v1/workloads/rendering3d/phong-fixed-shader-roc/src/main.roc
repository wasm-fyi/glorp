app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

isqrt_step : I32, I32, I32 -> I32
isqrt_step = |n, x, iter|
    if iter >= 12 {
        x
    } else if x <= 0 {
        0
    } else {
        nx = (x + n // x) // 2
        if nx >= x { x } else { isqrt_step(n, nx, iter + 1) }
    }

isqrt : I32 -> I32
isqrt = |n|
    if n <= 0 {
        0
    } else {
        isqrt_step(n, n // 2 + 1, 0)
    }

clamp_pos : I32 -> I32
clamp_pos = |x| if x < 0 { 0 } else { x }

dot3 : I32, I32, I32, I32, I32, I32 -> I32
dot3 = |ax, ay, az, bx, by, bz|
    ((ax.to_i64() * bx.to_i64() + ay.to_i64() * by.to_i64() + az.to_i64() * bz.to_i64()) // 1024).to_i32_wrap()

spec_pow : I32, I32, I32 -> I32
spec_pow = |base, exp, acc|
    if exp <= 0 {
        acc
    } else {
        next = ((acc.to_i64() * base.to_i64()) // 1024).to_i32_wrap()
        spec_pow(base, exp - 1, next)
    }

shade_pixel : I32, I32, I32 -> I32
shade_pixel = |gx, gy, light_idx| {
    # Synthetic surface normal on a bumpy sphere patch
    nx_raw = (gx - 16) * 58 + ((gx * gy) % 19 - 9) * 12
    ny_raw = (gy - 16) * 58 + ((gx + gy * 3) % 17 - 8) * 12
    nz_raw = 720 + ((gx * 5 + gy * 7) % 64)
    nlen = isqrt(nx_raw * nx_raw + ny_raw * ny_raw + nz_raw * nz_raw)
    denom = if nlen < 1 { 1 } else { nlen }
    nx = (nx_raw * 1024) // denom
    ny = (ny_raw * 1024) // denom
    nz = (nz_raw * 1024) // denom

    # Light direction varies with light_idx
    lx = if light_idx == 0 { 591 } else if light_idx == 1 { -480 } else { 320 }
    ly = if light_idx == 0 { 591 } else if light_idx == 1 { 640 } else { -512 }
    lz = if light_idx == 0 { 548 } else if light_idx == 1 { 600 } else { 826 }

    # View direction (0, 0, 1024) -> half vector H = normalize(L + V)
    hx_raw = lx
    hy_raw = ly
    hz_raw = lz + 1024
    hlen = isqrt(hx_raw * hx_raw + hy_raw * hy_raw + hz_raw * hz_raw)
    hden = if hlen < 1 { 1 } else { hlen }
    hx = (hx_raw * 1024) // hden
    hy = (hy_raw * 1024) // hden
    hz = (hz_raw * 1024) // hden

    ndotl = clamp_pos(dot3(nx, ny, nz, lx, ly, lz))
    ndoth = clamp_pos(dot3(nx, ny, nz, hx, hy, hz))
    spec = spec_pow(ndoth, 6, 1024)

    ambient = 96
    diffuse = (ndotl * 720) // 1024
    specular = (spec * 512) // 1024
    ambient + diffuse + specular
}

scan_x : I32, I32, I32, I32 -> I32
scan_x = |gx, gy, light_idx, acc|
    if gx >= 32 {
        acc
    } else {
        lum = shade_pixel(gx, gy, light_idx)
        next = norm_mod(acc * 31 + lum + gx * 7 + gy * 13)
        scan_x(gx + 1, gy, light_idx, next)
    }

scan_y : I32, I32, I32 -> I32
scan_y = |gy, light_idx, acc|
    if gy >= 32 {
        acc
    } else {
        scan_y(gy + 1, light_idx, scan_x(0, gy, light_idx, acc))
    }

run_lights : I32, I32 -> I32
run_lights = |li, acc|
    if li >= 3 {
        acc
    } else {
        run_lights(li + 1, scan_y(0, li, acc))
    }

main! = || run_lights(0, 17)
