app [main!] { pf: platform "./platform/main.roc" }

# Asymmetric cubic soft-clipper in Q12 fixed point (1.0 == 4096)
soft_clip : I32, I32 -> I32
soft_clip = |x, bias| {
    shifted = x + bias
    clamped = if shifted > 4096 { 4096 } else if shifted < -4096 { -4096 } else { shifted }
    c64 = I32.to_i64(clamped)
    # y = x - x^3 / 3  in Q12
    cube = (c64 * c64) // 4096
    cubic = (cube * c64) // (4096 * 3)
    I64.to_i32_wrap(c64 - cubic)
}

# Process one gain stage with 1-pole crossover split, waveshaping, and DC blocker
process_stage : I32, I32, I32, I32, I32, I32, I32, I32 -> I32
process_stage = |t, n, gain, bias, lp_state, dc_x, dc_y, acc|
    if t >= n {
        acc
    } else {
        # Synthetic multi-tone input waveform
        raw = (((t * 173) % 2048) - 1024) + (((t * 419) % 1024) - 512)
        # Split into low and high bands via 1-pole LPF
        next_lp = lp_state + (raw - lp_state) // 8
        high = raw - next_lp
        # Drive high band through asymmetric cubic soft-clipper
        driven = (high * gain) // 256
        shaped = soft_clip(driven, bias)
        mixed = next_lp + shaped
        # DC-blocking high-pass filter: y[n] = x[n] - x[n-1] + 0.992 * y[n-1]
        next_dc_y = mixed - dc_x + (dc_y * 254) // 256
        acc2 = (acc * 31 + next_dc_y + 16384) % 16777213
        process_stage(t + 1, n, gain, bias, next_lp, mixed, next_dc_y, acc2)
    }

run_bank : I32, I32 -> I32
run_bank = |stage, acc|
    if stage >= 5 {
        acc
    } else {
        gain = 320 + stage * 180
        bias = 128 + stage * 96
        out = process_stage(0, 400, gain, bias, 0, 0, 0, acc)
        run_bank(stage + 1, out)
    }

main! = || {
    res = run_bank(0, 61) % 16777213
    res
}
