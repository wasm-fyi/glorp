app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# '*' = 42, '?' = 63
glob_loop : List(I32), List(I32), U64, U64, I32, U64 -> Bool
glob_loop = |pat, txt, pi, ti, star_p, star_t| {
    plen = List.len(pat)
    tlen = List.len(txt)
    if ti >= tlen {
        if pi < plen and get_i32(pat, pi) == 42 {
            glob_loop(pat, txt, pi + 1, ti, star_p, star_t)
        } else {
            pi >= plen
        }
    } else if pi < plen and (get_i32(pat, pi) == 63 or get_i32(pat, pi) == get_i32(txt, ti)) {
        glob_loop(pat, txt, pi + 1, ti + 1, star_p, star_t)
    } else if pi < plen and get_i32(pat, pi) == 42 {
        glob_loop(pat, txt, pi + 1, ti, pi.to_i32_wrap(), ti)
    } else if star_p >= 0 {
        glob_loop(pat, txt, star_p.to_u64_wrap() + 1, star_t + 1, star_p, star_t + 1)
    } else {
        False
    }
}

build_path : U64, U64, List(I32) -> List(I32)
build_path = |i, seed, acc|
    if i >= 16 {
        acc
    } else {
        ch = if i == 3 or i == 9 { 47 } else { (97 + ((seed * 13 + i * 7) % 6)).to_i32_wrap() }
        build_path(i + 1, seed, List.append(acc, ch))
    }

build_pat : U64, U64, List(I32) -> List(I32)
build_pat = |i, seed, acc|
    if i >= 8 {
        acc
    } else {
        ch = if i == 1 or i == 5 {
            42
        } else if i == 3 {
            63
        } else if i == 4 {
            47
        } else {
            (97 + ((seed * 11 + i * 5) % 6)).to_i32_wrap()
        }
        build_pat(i + 1, seed, List.append(acc, ch))
    }

run_pairs : U64, I32 -> I32
run_pairs = |k, acc|
    if k >= 120 {
        acc
    } else {
        txt = build_path(0, k + 1, [])
        pat = build_pat(0, (k // 2) + 1, [])
        m = if glob_loop(pat, txt, 0, 0, -1, 0) { 1 } else { 0 }
        run_pairs(k + 1, mod_p(acc * 29 + m * 17 + (k % 13).to_i32_wrap() + 1))
    }

main! : () => I32
main! = || run_pairs(0, 0)
