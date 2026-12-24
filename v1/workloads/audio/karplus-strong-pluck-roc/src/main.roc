app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

# Initialize circular delay line with deterministic white noise excitation
init_delay : U64, U64, I32, List(I32) -> List(I32)
init_delay = |i, n, seed, buf|
    if i >= n {
        buf
    } else {
        next_seed = (seed * 1103 + 12345) % 65521
        sample = (next_seed % 16384) - 8192
        init_delay(i + 1, n, next_seed, List.append(buf, sample))
    }

# Karplus-Strong waveguide: circular delay line with 2-tap averaging LPF and decay
step_ks : U64, U64, U64, List(I32), I32 -> I32
step_ks = |t, total, len, buf, acc|
    if t >= total {
        acc
    } else {
        idx = t % len
        next_idx = (idx + 1) % len
        s0 = get_i(buf, idx)
        s1 = get_i(buf, next_idx)
        # Low-pass average with 0.996 damping factor (255/256)
        avg = (s0 + s1) // 2
        damped = (avg * 255) // 256
        buf2 = set_i(buf, idx, damped)
        acc2 = (acc * 31 + damped + 16384) % 16777213
        step_ks(t + 1, total, len, buf2, acc2)
    }

pluck_strings : U64, I32 -> I32
pluck_strings = |s, acc|
    if s >= 4 {
        acc
    } else {
        delay_len = 37 + s * 11
        seed = 97 + U64.to_i32_wrap(s) * 211
        buf = init_delay(0, delay_len, seed, [])
        out = step_ks(0, 600, delay_len, buf, acc)
        pluck_strings(s + 1, out)
    }

main! = || {
    res = pluck_strings(0, 17) % 16777213
    res
}
