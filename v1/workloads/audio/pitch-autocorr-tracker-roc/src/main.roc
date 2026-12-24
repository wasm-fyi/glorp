app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Generate synthetic quasi-periodic audio frame with target period
gen_frame : U64, U64, I32, I32, List(I32) -> List(I32)
gen_frame = |i, n, period, phase, xs|
    if i >= n {
        xs
    } else {
        t = (U64.to_i32_wrap(i) + phase) % period
        half = period // 2
        tri = if t < half { (t * 512) // half - 256 } else { ((period - t) * 512) // half - 256 }
        harm = ((t * 3) % period) * 128 // period - 64
        noise = ((U64.to_i32_wrap(i) * 37 + phase * 13) % 33) - 16
        gen_frame(i + 1, n, period, phase, List.append(xs, tri + harm + noise))
    }

# Compute integer autocorrelation at a given lag
corr_at_lag : U64, U64, U64, List(I32), I64 -> I64
corr_at_lag = |i, limit, lag, frame, sum|
    if i >= limit {
        sum
    } else {
        a = I32.to_i64(get_i(frame, i))
        b = I32.to_i64(get_i(frame, i + lag))
        corr_at_lag(i + 1, limit, lag, frame, sum + a * b)
    }

# Find peak autocorrelation lag in [min_lag, max_lag]
best_lag : U64, U64, U64, List(I32), U64, I64 -> U64
best_lag = |lag, max_lag, n, frame, best_l, best_v|
    if lag > max_lag {
        best_l
    } else {
        c = corr_at_lag(0, n - lag, lag, frame, 0)
        if c > best_v {
            best_lag(lag + 1, max_lag, n, frame, lag, c)
        } else {
            best_lag(lag + 1, max_lag, n, frame, best_l, best_v)
        }
    }

track_frames : I32, I32 -> I32
track_frames = |f, acc|
    if f >= 12 {
        acc
    } else {
        period = 14 + (f * 3) % 19
        frame = gen_frame(0, 96, period, f * 17, [])
        est = best_lag(10, 36, 96, frame, 10, -1000000000)
        acc2 = (acc * 131 + U64.to_i32_wrap(est) * 7 + period) % 16777213
        track_frames(f + 1, acc2)
    }

main! = || {
    res = track_frames(0, 53) % 16777213
    res
}
