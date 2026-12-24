app [main!] { pf: platform "./platform/main.roc" }

abs_i : I32 -> I32
abs_i = |x| if x < 0 { 0 - x } else { x }

# Process one telemetry channel with EWMA mean & EWMA variance (Q8 fixed-point, alpha = 1/8)
# Flag anomaly spikes when residual^2 > 6 * ewma_var
score_channel : I32, I32, I32, I32, I32, I32, I32 -> I32
score_channel = |t, n, seed, mean_q8, var_q8, spikes, acc|
    if t >= n {
        (acc * 31 + spikes * 131 + mean_q8) % 16777213
    } else {
        ns = (seed * 173 + 47) % 2003
        # Smooth baseline + noise + occasional injected anomaly spike
        base = 500 + ((t * 7) % 120)
        noise = (ns % 41) - 20
        spike = if (ns % 29) == 0 { 160 } else if (ns % 37) == 0 { -170 } else { 0 }
        x_q8 = (base + noise + spike) * 256

        diff = x_q8 - mean_q8
        # Update EWMA mean: m += (x - m) / 8
        next_mean = mean_q8 + diff // 8
        # Compute scaled squared residual in Q8: (diff/256)^2 * 256
        ad = abs_i(diff) // 16
        sq_q8 = (ad * ad)
        next_var = var_q8 + (sq_q8 - var_q8) // 8
        # Approximate z^2 = sq_q8 / max(var_q8, 256)
        denom = if var_q8 > 256 { var_q8 } else { 256 }
        z2_x16 = (sq_q8 * 16) // denom
        is_anom = if t >= 8 and z2_x16 > 96 { 1 } else { 0 }
        acc2 = (acc * 31 + z2_x16 + is_anom * 97) % 16777213
        score_channel(t + 1, n, ns, next_mean, next_var, spikes + is_anom, acc2)
    }

run_channels : I32, I32 -> I32
run_channels = |ch, acc|
    if ch >= 8 {
        acc
    } else {
        out = score_channel(0, 220, 31 + ch * 109, 500 * 256, 4096, 0, acc)
        run_channels(ch + 1, out)
    }

main! = || run_channels(0, 17) % 16777213
