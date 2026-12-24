app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

set_at : List(I32), U64, I32 -> List(I32)
set_at = |xs, idx, val| match List.set(xs, idx, val) {
    Ok(ys) => ys
    Err(_) => xs
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

init_zeros : U64, U64, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

step_fsm : I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> I32
step_fsm = |i, n, seed, st, errs, cool, probes, trips, acc| if i >= n {
    (acc + trips * 257) % mod_val
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    up = s2 % 16
    u = to_u64(up)
    is_err = ((s2 // 16) % 10) < (3 + (up % 4))
    cur_st = get_at(st, u)
    cur_err = get_at(errs, u)
    cur_cool = get_at(cool, u)
    cur_pr = get_at(probes, u)
    if cur_st == 0 {
        if is_err {
            e2 = cur_err + 1
            if e2 >= 5 {
                st2 = set_at(st, u, 1)
                errs2 = set_at(errs, u, 0)
                cool2 = set_at(cool, u, 6 + (up % 5))
                acc2 = (acc * 13 + up + 101) % mod_val
                step_fsm(i + 1, n, s2, st2, errs2, cool2, probes, trips + 1, acc2)
            } else {
                errs2 = set_at(errs, u, e2)
                acc2 = (acc * 13 + e2 + 7) % mod_val
                step_fsm(i + 1, n, s2, st, errs2, cool, probes, trips, acc2)
            }
        } else {
            e2 = if cur_err > 0 { cur_err - 1 } else { 0 }
            errs2 = set_at(errs, u, e2)
            acc2 = (acc * 13 + up + 3) % mod_val
            step_fsm(i + 1, n, s2, st, errs2, cool, probes, trips, acc2)
        }
    } else if cur_st == 1 {
        c2 = cur_cool - 1
        if c2 <= 0 {
            st2 = set_at(st, u, 2)
            cool2 = set_at(cool, u, 0)
            probes2 = set_at(probes, u, 0)
            acc2 = (acc * 13 + up + 211) % mod_val
            step_fsm(i + 1, n, s2, st2, errs, cool2, probes2, trips, acc2)
        } else {
            cool2 = set_at(cool, u, c2)
            acc2 = (acc * 13 + c2 + 19) % mod_val
            step_fsm(i + 1, n, s2, st, errs, cool2, probes, trips, acc2)
        }
    } else {
        if is_err {
            st2 = set_at(st, u, 1)
            cool2 = set_at(cool, u, 8)
            probes2 = set_at(probes, u, 0)
            acc2 = (acc * 13 + up + 307) % mod_val
            step_fsm(i + 1, n, s2, st2, errs, cool2, probes2, trips + 1, acc2)
        } else {
            p2 = cur_pr + 1
            if p2 >= 3 {
                st2 = set_at(st, u, 0)
                probes2 = set_at(probes, u, 0)
                acc2 = (acc * 13 + up + 409) % mod_val
                step_fsm(i + 1, n, s2, st2, errs, cool, probes2, trips, acc2)
            } else {
                probes2 = set_at(probes, u, p2)
                acc2 = (acc * 13 + p2 + 53) % mod_val
                step_fsm(i + 1, n, s2, st, errs, cool, probes2, trips, acc2)
            }
        }
    }
}

main! = || {
    st = init_zeros(0, 16, List.with_capacity(16))
    errs = init_zeros(0, 16, List.with_capacity(16))
    cool = init_zeros(0, 16, List.with_capacity(16))
    probes = init_zeros(0, 16, List.with_capacity(16))
    step_fsm(0, 600, 99173, st, errs, cool, probes, 0, 29)
}
