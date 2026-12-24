app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Log-scaled emission scores (scaled by 100) for state 0 (background) vs state 1 (CpG island)
# Bases: 0=A, 1=C, 2=G, 3=T
emit_score : I32, I32 -> I32
emit_score = |state, base|
    if state == 0 {
        if base == 0 or base == 3 { -120 } else { -160 }
    } else {
        if base == 1 or base == 2 { -105 } else { -195 }
    }

# Backtrack decoded state path and hash it
backtrack : U64, I32, List(I32), List(I32), I32 -> I32
backtrack = |i, st, bt0, bt1, acc| {
    acc2 = (acc * 31 + st + 1) % 16777213
    if i == 0 {
        acc2
    } else {
        prev = if st == 0 { get_i(bt0, i) } else { get_i(bt1, i) }
        backtrack(i - 1, prev, bt0, bt1, acc2)
    }
}

# Viterbi forward pass storing backpointers in bt0, bt1 then backtracking
viterbi_run : U64, U64, I32, I32, I32, List(I32), List(I32) -> I32
viterbi_run = |i, n, seed, v0, v1, bt0, bt1|
    if i >= n {
        end_st = if v1 > v0 { 1 } else { 0 }
        backtrack(n - 1, end_st, bt0, bt1, 17)
    } else {
        ns = (seed * 137 + 59) % 1009
        region = (U64.to_i32_wrap(i) // 32) % 2
        base = if region == 1 {
            if (ns % 5) < 4 { 1 + (ns % 2) } else { (ns % 2) * 3 }
        } else {
            ns % 4
        }
        s00 = v0 - 5
        s10 = v1 - 230
        best0 = if s00 >= s10 { s00 } else { s10 }
        p0 = if s00 >= s10 { 0 } else { 1 }
        nv0 = best0 + emit_score(0, base)

        s01 = v0 - 230
        s11 = v1 - 12
        best1 = if s11 >= s01 { s11 } else { s01 }
        p1 = if s11 >= s01 { 1 } else { 0 }
        nv1 = best1 + emit_score(1, base)

        viterbi_run(i + 1, n, ns, nv0, nv1, List.append(bt0, p0), List.append(bt1, p1))
    }

main! = || viterbi_run(0, 320, 41, -70, -70, [], []) % 16777213
