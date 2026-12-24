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

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : I32, List(I32) -> List(I32)
make_zeros = |n, xs|
    if n <= 0 { xs } else { make_zeros(n - 1, List.append(xs, 0)) }

# Channel state: 0 = OK, 1 = FIRING, 2 = COOLDOWN
# Hysteresis: 3 consecutive breaches >= 80 to fire; 2 consecutive readings <= 60 to clear; 5-tick cooldown
step_channels : I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> (List(I32), List(I32), List(I32), List(I32), I32, I32)
step_channels = |ch, tick, states, streaks, ok_cnts, cools, fired, suppressed|
    if ch >= 64 {
        (states, streaks, ok_cnts, cools, fired, suppressed)
    } else {
        cu = ch.to_u64_wrap()
        # Synthetic noisy metric oscillating around thresholds [60..80]
        wave = ((tick * 13 + ch * 29) % 100)
        spike = if (tick + ch) % 11 < 4 { 35 } else { 0 }
        metric = (wave * 7) // 10 + spike

        st = get_i(states, cu)
        strk = get_i(streaks, cu)
        okc = get_i(ok_cnts, cu)
        cd = get_i(cools, cu)

        if st == 0 {
            if metric >= 80 {
                ns = strk + 1
                if ns >= 3 {
                    step_channels(
                        ch + 1, tick,
                        set_i(states, cu, 1), set_i(streaks, cu, 0), set_i(ok_cnts, cu, 0), cools,
                        fired + 1, suppressed,
                    )
                } else {
                    step_channels(ch + 1, tick, states, set_i(streaks, cu, ns), ok_cnts, cools, fired, suppressed)
                }
            } else {
                step_channels(ch + 1, tick, states, set_i(streaks, cu, 0), ok_cnts, cools, fired, suppressed)
            }
        } else if st == 1 {
            if metric <= 60 {
                no = okc + 1
                if no >= 2 {
                    step_channels(
                        ch + 1, tick,
                        set_i(states, cu, 2), streaks, set_i(ok_cnts, cu, 0), set_i(cools, cu, 5),
                        fired, suppressed,
                    )
                } else {
                    step_channels(ch + 1, tick, states, streaks, set_i(ok_cnts, cu, no), cools, fired, suppressed)
                }
            } else {
                step_channels(ch + 1, tick, states, streaks, set_i(ok_cnts, cu, 0), cools, fired, suppressed)
            }
        } else {
            # COOLDOWN: suppress re-triggering flaps while cooling down
            sup2 = if metric >= 80 { suppressed + 1 } else { suppressed }
            ncd = cd - 1
            if ncd <= 0 {
                step_channels(
                    ch + 1, tick,
                    set_i(states, cu, 0), set_i(streaks, cu, 0), ok_cnts, set_i(cools, cu, 0),
                    fired, sup2,
                )
            } else {
                step_channels(ch + 1, tick, states, streaks, ok_cnts, set_i(cools, cu, ncd), fired, sup2)
            }
        }
    }

sim_ticks : I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> (List(I32), I32, I32)
sim_ticks = |tick, states, streaks, ok_cnts, cools, fired, suppressed|
    if tick >= 128 {
        (states, fired, suppressed)
    } else {
        (s2, st2, ok2, cd2, f2, sup2) = step_channels(0, tick, states, streaks, ok_cnts, cools, fired, suppressed)
        sim_ticks(tick + 1, s2, st2, ok2, cd2, f2, sup2)
    }

hash_states : List(I32), I32, I32 -> I32
hash_states = |states, i, acc|
    if i >= 64 { acc } else { hash_states(states, i + 1, norm_mod(acc * 31 + get_i(states, i.to_u64_wrap()) + 1)) }

main! = || {
    z64 = make_zeros(64, [])
    (states, fired, suppressed) = sim_ticks(0, z64, z64, z64, z64, 0, 0)
    hash_states(states, 0, norm_mod(fired * 131 + suppressed * 29 + 157))
}
