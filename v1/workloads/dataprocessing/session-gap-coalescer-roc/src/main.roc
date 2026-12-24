app [main!] { pf: platform "./platform/main.roc" }

# Coalesce sorted activity intervals [start, end] for one user with session gap timeout=30
coalesce_user : I32, I32, I32, I32, I32, I32, I32, I32, I32 -> I32
coalesce_user = |i, n, seed, last_t, cur_start, cur_end, sessions, total_dur, acc|
    if i >= n {
        final_dur = total_dur + (cur_end - cur_start)
        (acc * 31 + sessions * 97 + final_dur) % 16777213
    } else {
        ns = (seed * 137 + 53) % 1009
        # Gap to next activity interval: mostly short (<30), occasionally a session break (>=30)
        gap = if (ns % 7) == 0 { 35 + (ns % 90) } else { ns % 28 }
        dur = (ns % 25) + 4
        s_start = last_t + gap
        s_end = s_start + dur
        if i == 0 {
            coalesce_user(i + 1, n, ns, s_end, s_start, s_end, 1, 0, acc)
        } else if s_start <= cur_end + 30 {
            # Merge into current session
            new_end = if s_end > cur_end { s_end } else { cur_end }
            coalesce_user(i + 1, n, ns, s_end, cur_start, new_end, sessions, total_dur, acc)
        } else {
            # Close previous session and open a new one
            closed_dur = cur_end - cur_start
            acc2 = (acc * 31 + closed_dur + cur_start % 997) % 16777213
            coalesce_user(i + 1, n, ns, s_end, s_start, s_end, sessions + 1, total_dur + closed_dur, acc2)
        }
    }

run_users : I32, I32 -> I32
run_users = |u, acc|
    if u >= 12 {
        acc
    } else {
        out = coalesce_user(0, 120, 29 + u * 83, 0, 0, 0, 0, 0, acc)
        run_users(u + 1, out)
    }

main! = || run_users(0, 23) % 16777213
