app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

# Online Welford's algorithm in scaled I64 fixed-point (scale = 1024)
# Avoids catastrophic cancellation even with large DC offsets (e.g., 10^6)
welford_stream : I32, I32, I64, I64, I64, I32 -> (I64, I64, I32)
welford_stream = |i, n, count, mean, m2, rng|
    if i >= n {
        (mean, m2, rng)
    } else {
        r1 = ((rng.to_i64() * 1103515245 + 12345) % 2147483647).to_i32_wrap()
        # Large DC baseline + small sensor fluctuations (scaled by 1024)
        sample_raw = 500000 + ((r1 // 256) % 401 - 200) + ((i * 13) % 37 - 18)
        x = sample_raw.to_i64() * 1024
        c_next = count + 1
        delta = x - mean
        mean_next = mean + delta // c_next
        delta2 = x - mean_next
        # Keep m2 scaled by 1024 (delta * delta2 // 1024)
        m2_next = m2 + (delta * delta2) // 1024
        welford_stream(i + 1, n, c_next, mean_next, m2_next, r1)
    }

run_batches : I32, I32, I32 -> I32
run_batches = |b, rng, acc|
    if b >= 20 {
        acc
    } else {
        n = 128
        (mean, m2, rng2) = welford_stream(0, n, 0, 0, 0, rng)
        var_scaled = m2 // (n - 1).to_i64()
        m_i32 = ((mean // 1024) % mod_val.to_i64()).to_i32_wrap()
        v_i32 = ((var_scaled // 1024) % mod_val.to_i64()).to_i32_wrap()
        run_batches(b + 1, rng2, norm_mod(acc * 31 + m_i32 + v_i32 * 7))
    }

main! = || run_batches(0, 777123, 139)
