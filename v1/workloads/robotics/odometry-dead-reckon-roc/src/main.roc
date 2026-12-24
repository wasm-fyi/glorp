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

# Build 17-entry quarter-wave sine LUT (scale 4096) via parabolic approximation + refinement
build_sin_lut : I32, List(I32) -> List(I32)
build_sin_lut = |i, xs|
    if i > 16 {
        xs
    } else {
        # Exact rounded values of round(4096 * sin(i * pi / 32))
        v =
            if i == 0 { 0 }
            else if i == 1 { 401 }
            else if i == 2 { 799 }
            else if i == 3 { 1189 }
            else if i == 4 { 1567 }
            else if i == 5 { 1931 }
            else if i == 6 { 2276 }
            else if i == 7 { 2598 }
            else if i == 8 { 2896 }
            else if i == 9 { 3166 }
            else if i == 10 { 3406 }
            else if i == 11 { 3612 }
            else if i == 12 { 3784 }
            else if i == 13 { 3920 }
            else if i == 14 { 4017 }
            else if i == 15 { 4076 }
            else { 4096 }
        build_sin_lut(i + 1, List.append(xs, v))
    }

sin_lut : List(I32), I32 -> I32
sin_lut = |lut, ang| {
    # ang in [0..63]
    m = ((ang % 64) + 64) % 64
    if m <= 16 { get_i(lut, m.to_u64_wrap()) }
    else if m <= 32 { get_i(lut, (32 - m).to_u64_wrap()) }
    else if m <= 48 { -get_i(lut, (m - 32).to_u64_wrap()) }
    else { -get_i(lut, (64 - m).to_u64_wrap()) }
}

cos_lut : List(I32), I32 -> I32
cos_lut = |lut, ang| sin_lut(lut, ang + 16)

# Linear interpolation between adjacent LUT bins (theta in [0..4095] = 64 * 64)
sin_interp : List(I32), I32 -> I32
sin_interp = |lut, theta| {
    t = ((theta % 4096) + 4096) % 4096
    bin = t // 64
    frac = t % 64
    s0 = sin_lut(lut, bin)
    s1 = sin_lut(lut, bin + 1)
    s0 + ((s1 - s0) * frac) // 64
}

cos_interp : List(I32), I32 -> I32
cos_interp = |lut, theta| sin_interp(lut, theta + 1024)

# Integrate wheel encoder ticks using midpoint Runge-Kutta dead reckoning
odom_loop : List(I32), I32, I32, I32, I32, I32 -> I32
odom_loop = |lut, step, x, y, theta, acc|
    if step >= 600 {
        acc
    } else {
        # Synthetic left/right encoder tick deltas (mm-scaled)
        phase = (step // 40) % 5
        dl = if phase == 0 { 48 } else if phase == 1 { 56 } else if phase == 2 { 34 } else if phase == 3 { 60 } else { 42 }
        dr = if phase == 0 { 48 } else if phase == 1 { 40 } else if phase == 2 { 52 } else if phase == 3 { 46 } else { 58 }
        jitter = (step * 13) % 7 - 3
        dl_j = dl + jitter
        dr_j = dr - jitter

        # Wheelbase = 320 ticks per radian -> dtheta in 4096-unit circle
        ds = (dl_j + dr_j) * 16
        dtheta = ((dr_j - dl_j) * 4096) // 2010
        mid_theta = theta + dtheta // 2

        dx = ((ds.to_i64() * cos_interp(lut, mid_theta).to_i64()) // 4096).to_i32_wrap()
        dy = ((ds.to_i64() * sin_interp(lut, mid_theta).to_i64()) // 4096).to_i32_wrap()

        x_next = x + dx
        y_next = y + dy
        theta_next = ((theta + dtheta) % 4096 + 4096) % 4096
        next_acc = norm_mod(acc * 31 + x_next + y_next * 3 + theta_next)
        odom_loop(lut, step + 1, x_next, y_next, theta_next, next_acc)
    }

main! = || {
    lut = build_sin_lut(0, [])
    odom_loop(lut, 0, 0, 0, 0, 37)
}
