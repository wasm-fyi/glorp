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

# Fixed-point sin(angle) where angle in [0..63] represents [0..2*pi), output scale 1024
sin_q : I32 -> I32
sin_q = |q|
    if q == 0 { 0 }
    else if q == 1 { 100 }
    else if q == 2 { 200 }
    else if q == 3 { 297 }
    else if q == 4 { 392 }
    else if q == 5 { 483 }
    else if q == 6 { 569 }
    else if q == 7 { 650 }
    else if q == 8 { 724 }
    else if q == 9 { 792 }
    else if q == 10 { 851 }
    else if q == 11 { 903 }
    else if q == 12 { 946 }
    else if q == 13 { 980 }
    else if q == 14 { 1004 }
    else if q == 15 { 1019 }
    else { 1024 }

sin64 : I32 -> I32
sin64 = |a| {
    m = ((a % 64) + 64) % 64
    if m <= 16 { sin_q(m) }
    else if m <= 32 { sin_q(32 - m) }
    else if m <= 48 { -sin_q(m - 32) }
    else { -sin_q(64 - m) }
}

cos64 : I32 -> I32
cos64 = |a| sin64(a + 16)

build_waypoints : I32, List(I32) -> List(I32)
build_waypoints = |i, xs|
    if i >= 40 {
        xs
    } else {
        wx = i * 400 + (sin64(i * 3) * 300) // 1024
        wy = (cos64(i * 2) * 900) // 1024 + i * 120
        build_waypoints(i + 1, List.append(List.append(xs, wx), wy))
    }

find_lookahead : List(I32), I32, I32, I32, I32 -> I32
find_lookahead = |wps, idx, rx, ry, look_sq|
    if idx >= 39 {
        39
    } else {
        wx = get_i(wps, (idx * 2).to_u64_wrap())
        wy = get_i(wps, (idx * 2 + 1).to_u64_wrap())
        dx = wx - rx
        dy = wy - ry
        d2 = dx * dx + dy * dy
        if d2 >= look_sq {
            idx
        } else {
            find_lookahead(wps, idx + 1, rx, ry, look_sq)
        }
    }

pursue_loop : List(I32), I32, I32, I32, I32, I32, I32 -> I32
pursue_loop = |wps, step, wp_idx, rx, ry, heading, acc|
    if step >= 180 {
        acc
    } else {
        la_idx = find_lookahead(wps, wp_idx, rx, ry, 500 * 500)
        tx = get_i(wps, (la_idx * 2).to_u64_wrap())
        ty = get_i(wps, (la_idx * 2 + 1).to_u64_wrap())
        dx = tx - rx
        dy = ty - ry

        # Transform target into robot frame
        ch = cos64(heading // 16)
        sh = sin64(heading // 16)
        local_y = ((dy.to_i64() * ch.to_i64() - dx.to_i64() * sh.to_i64()) // 1024).to_i32_wrap()
        dist_sq = dx * dx + dy * dy
        denom = if dist_sq < 2500 { 2500 } else { dist_sq }

        # Curvature kappa = 2 * local_y / L^2 (scaled by 65536)
        kappa = ((local_y.to_i64() * 131072) // denom.to_i64()).to_i32_wrap()
        # Differential drive wheel commands (v_base = 180, wheel_base = 240)
        omega = (kappa * 180) // 4096
        v_left = 180 - omega // 2
        v_right = 180 + omega // 2

        heading_next = (heading + omega // 4) % 1024
        rx_next = rx + (180 * ch) // 1024
        ry_next = ry + (180 * sh) // 1024
        next_acc = norm_mod(acc * 31 + kappa + v_left * 3 + v_right * 5)
        pursue_loop(wps, step + 1, la_idx, rx_next, ry_next, heading_next, next_acc)
    }

main! = || {
    wps = build_waypoints(0, [])
    pursue_loop(wps, 0, 0, 0, 900, 0, 23)
}
