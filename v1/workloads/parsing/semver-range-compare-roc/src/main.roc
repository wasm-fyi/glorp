app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

cmp_ver : I32, I32, I32, I32, I32, I32 -> I32
cmp_ver = |a1, a2, a3, b1, b2, b3|
    if a1 != b1 {
        if a1 < b1 { -1 } else { 1 }
    } else if a2 != b2 {
        if a2 < b2 { -1 } else { 1 }
    } else if a3 != b3 {
        if a3 < b3 { -1 } else { 1 }
    } else {
        0
    }

# Caret range ^maj.min.pat
matches_caret : I32, I32, I32, I32, I32, I32 -> Bool
matches_caret = |vmaj, vmin, vpat, rmaj, rmin, rpat| {
    ge_lo = cmp_ver(vmaj, vmin, vpat, rmaj, rmin, rpat) >= 0
    (umaj, umin, upat) = if rmaj > 0 {
        (rmaj + 1, 0, 0)
    } else if rmin > 0 {
        (0, rmin + 1, 0)
    } else {
        (0, 0, rpat + 1)
    }
    ge_lo and cmp_ver(vmaj, vmin, vpat, umaj, umin, upat) < 0
}

# Tilde range ~maj.min.pat
matches_tilde : I32, I32, I32, I32, I32, I32 -> Bool
matches_tilde = |vmaj, vmin, vpat, rmaj, rmin, rpat|
    cmp_ver(vmaj, vmin, vpat, rmaj, rmin, rpat) >= 0
        and cmp_ver(vmaj, vmin, vpat, rmaj, rmin + 1, 0) < 0

eval_range : U64, I32, I32, I32, I32 -> I32
eval_range = |p, rmaj, rmin, rpat, acc|
    if p >= 64 {
        acc
    } else {
        pi = p.to_i32_wrap()
        vmaj = (pi * 3 + 1) % 5
        vmin = (pi * 7 + 2) % 12
        vpat = (pi * 11 + 5) % 20
        ok_c = if matches_caret(vmaj, vmin, vpat, rmaj, rmin, rpat) { 1 } else { 0 }
        ok_t = if matches_tilde(vmaj, vmin, vpat, rmaj, rmin, rpat) { 2 } else { 0 }
        eval_range(p + 1, rmaj, rmin, rpat, mod_p(acc * 29 + ok_c + ok_t + vmaj))
    }

run_queries : U64, I32 -> I32
run_queries = |q, acc|
    if q >= 40 {
        acc
    } else {
        qi = q.to_i32_wrap()
        rmaj = qi % 4
        rmin = (qi * 5 + 1) % 10
        rpat = (qi * 3 + 2) % 15
        run_queries(q + 1, eval_range(0, rmaj, rmin, rpat, acc))
    }

main! : () => I32
main! = || run_queries(0, 0)
