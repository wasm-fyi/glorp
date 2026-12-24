app [main!] { pf: platform "./platform/main.roc" }

# Parabolic fixed-point sine approximation on phase in [0, 4096) -> [-4096, 4096]
sin_q12 : I32 -> I32
sin_q12 = |raw_phase| {
    p = raw_phase % 4096
    ph = if p < 0 { p + 4096 } else { p }
    half = if ph >= 2048 { ph - 2048 } else { ph }
    # 4 * x * (2048 - x) / 1024 peaks at 4096 when x = 1024
    num = I32.to_i64(half) * I32.to_i64(2048 - half)
    mag = I64.to_i32_wrap(num // 256)
    if ph >= 2048 { 0 - mag } else { mag }
}

# Synthesize one FM bell partial pair (carrier + inharmonic modulator with decay)
synth_partial : I32, I32, I32, I32, I32, I32, I32, I32, I32 -> I32
synth_partial = |t, n, c_inc, m_inc, c_ph, m_ph, env_c, env_m, acc|
    if t >= n {
        acc
    } else {
        mod_sig = (sin_q12(m_ph) * env_m) // 4096
        car_sig = (sin_q12(c_ph + mod_sig) * env_c) // 4096
        next_env_c = (env_c * 4087) // 4096
        next_env_m = (env_m * 4072) // 4096
        acc2 = (acc * 31 + car_sig + 8192) % 16777213
        synth_partial(
            t + 1,
            n,
            c_inc,
            m_inc,
            (c_ph + c_inc) % 4096,
            (m_ph + m_inc) % 4096,
            next_env_c,
            next_env_m,
            acc2,
        )
    }

# Four inharmonic bell partials (ratios ~ 1.0, 1.414, 2.756, 5.404)
run_partials : I32, I32 -> I32
run_partials = |k, acc|
    if k >= 4 {
        acc
    } else {
        c_inc = if k == 0 { 47 } else if k == 1 { 67 } else if k == 2 { 129 } else { 253 }
        m_inc = if k == 0 { 66 } else if k == 1 { 95 } else if k == 2 { 183 } else { 358 }
        amp = 4096 - k * 600
        out = synth_partial(0, 450, c_inc, m_inc, k * 131, k * 257, amp, amp * 2, acc)
        run_partials(k + 1, out)
    }

main! = || {
    res = run_partials(0, 29) % 16777213
    res
}
