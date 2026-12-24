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

zeros : U64, U64, List(I32) -> List(I32)
zeros = |i, n, xs|
    if i >= n { xs } else { zeros(i + 1, n, List.append(xs, 0)) }

# Generate RNA sequence (0=A, 1=U, 2=C, 3=G)
gen_rna : U64, U64, I32, List(I32) -> List(I32)
gen_rna = |i, n, seed, seq|
    if i >= n {
        seq
    } else {
        ns = (seed * 73 + 41) % 251
        gen_rna(i + 1, n, ns, List.append(seq, ns % 4))
    }

# Watson-Crick + wobble GU pairing
can_pair : I32, I32 -> I32
can_pair = |a, b|
    if (a == 0 and b == 1) or (a == 1 and b == 0) {
        1
    } else if (a == 2 and b == 3) or (a == 3 and b == 2) {
        1
    } else if (a == 1 and b == 3) or (a == 3 and b == 1) {
        1
    } else {
        0
    }

max2 : I32, I32 -> I32
max2 = |a, b| if a > b { a } else { b }

# Bifurcation max over k in [i, j)
bifurc : U64, U64, U64, U64, List(I32), I32 -> I32
bifurc = |k, i, j, n, dp, best|
    if k >= j {
        best
    } else {
        cand = get_i(dp, i * n + k) + get_i(dp, (k + 1) * n + j)
        bifurc(k + 1, i, j, n, dp, max2(best, cand))
    }

fill_span : U64, U64, U64, List(I32), List(I32) -> List(I32)
fill_span = |i, span, n, rna, dp|
    if i + span >= n {
        dp
    } else {
        j = i + span
        b1 = max2(get_i(dp, (i + 1) * n + j), get_i(dp, i * n + (j - 1)))
        pair_score = if span >= 3 {
            get_i(dp, (i + 1) * n + (j - 1)) + can_pair(get_i(rna, i), get_i(rna, j))
        } else {
            0
        }
        b2 = max2(b1, pair_score)
        b3 = bifurc(i, i, j, n, dp, b2)
        fill_span(i + 1, span, n, rna, set_i(dp, i * n + j, b3))
    }

nussinov : U64, U64, List(I32), List(I32) -> I32
nussinov = |span, n, rna, dp|
    if span >= n {
        get_i(dp, n - 1)
    } else {
        dp2 = fill_span(0, span, n, rna, dp)
        nussinov(span + 1, n, rna, dp2)
    }

run_hairpins : I32, I32 -> I32
run_hairpins = |h, acc|
    if h >= 5 {
        acc
    } else {
        n = 26
        rna = gen_rna(0, n, 17 + h * 37, [])
        dp = zeros(0, n * n, [])
        pairs = nussinov(1, n, rna, dp)
        run_hairpins(h + 1, (acc * 131 + pairs * 17 + h) % 16777213)
    }

main! = || {
    res = run_hairpins(0, 23) % 16777213
    res
}
