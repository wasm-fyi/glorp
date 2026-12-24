app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

# Constant-velocity 1D integer Kalman filter (fixed-point scale = 1024, dt = 1)
kalman_loop : I32, I32, I32, I32, I32, I32, I32, I32, I32, I32 -> I32
kalman_loop = |step, max_steps, x, v, p00, p01, p11, true_x, rng, acc|
    if step >= max_steps {
        acc
    } else {
        # Advance true target with gentle acceleration profile + LCG measurement noise
        true_v = 120 + ((step // 25) % 4) * 35 - 50
        tx_next = true_x + true_v
        rng_next = ((rng.to_i64() * 1103515245 + 12345) % 2147483647).to_i32_wrap()
        noise = ((rng_next // 256) % 161) - 80
        z = tx_next + noise

        # Predict step: x_p = x + v, P_p = F * P * F^T + Q
        xp = x + v
        vp = v
        q00 = 32
        q01 = 16
        q11 = 24
        pp00 = p00 + 2 * p01 + p11 + q00
        pp01 = p01 + p11 + q01
        pp11 = p11 + q11

        # Update step: S = pp00 + R, K = [pp00/S, pp01/S] (scale 1024)
        r_meas = 2560
        s_den = pp00 + r_meas
        k0 = ((pp00.to_i64() * 1024) // s_den.to_i64()).to_i32_wrap()
        k1 = ((pp01.to_i64() * 1024) // s_den.to_i64()).to_i32_wrap()

        innov = z - xp
        x_new = xp + ((k0.to_i64() * innov.to_i64()) // 1024).to_i32_wrap()
        v_new = vp + ((k1.to_i64() * innov.to_i64()) // 1024).to_i32_wrap()

        # Covariance update: P = (I - K H) P_p
        p00_new = pp00 - ((k0.to_i64() * pp00.to_i64()) // 1024).to_i32_wrap()
        p01_new = pp01 - ((k0.to_i64() * pp01.to_i64()) // 1024).to_i32_wrap()
        p11_new = pp11 - ((k1.to_i64() * pp01.to_i64()) // 1024).to_i32_wrap()

        p00_c = if p00_new < 8 { 8 } else { p00_new }
        p11_c = if p11_new < 8 { 8 } else { p11_new }

        next_acc = norm_mod(acc * 31 + x_new + v_new * 7 + p00_c)
        kalman_loop(step + 1, max_steps, x_new, v_new, p00_c, p01_new, p11_c, tx_next, rng_next, next_acc)
    }

run_tracks : I32, I32 -> I32
run_tracks = |t, acc|
    if t >= 10 {
        acc
    } else {
        seed = 1337 + t * 9973
        next = kalman_loop(0, 200, t * 500, 80, 1024, 0, 512, t * 500, seed, acc)
        run_tracks(t + 1, next)
    }

main! = || run_tracks(0, 41)
