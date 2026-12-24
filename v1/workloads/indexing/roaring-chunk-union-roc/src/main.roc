app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

build_sparse : U64, U64, I32, I32, List(I32) -> List(I32)
build_sparse = |i, n, cur, seed, acc|
    if i >= n {
        acc
    } else {
        step = 1 + ((i.to_i32_wrap() * seed + 5) % 19)
        ncur = cur + step
        build_sparse(i + 1, n, ncur, seed, List.append(acc, ncur))
    }

union_sparse : List(I32), List(I32), U64, U64, I32, I32 -> (I32, I32)
union_sparse = |a, b, ia, ib, ucnt, icnt|
    if ia >= List.len(a) and ib >= List.len(b) {
        (ucnt, icnt)
    } else if ia >= List.len(a) {
        union_sparse(a, b, ia, ib + 1, ucnt + 1, icnt)
    } else if ib >= List.len(b) {
        union_sparse(a, b, ia + 1, ib, ucnt + 1, icnt)
    } else {
        va = get_i32(a, ia)
        vb = get_i32(b, ib)
        if va == vb {
            union_sparse(a, b, ia + 1, ib + 1, ucnt + 1, icnt + 1)
        } else if va < vb {
            union_sparse(a, b, ia + 1, ib, ucnt + 1, icnt)
        } else {
            union_sparse(a, b, ia, ib + 1, ucnt + 1, icnt)
        }
    }

popcount24 : U64, I32 -> I32
popcount24 = |w, acc|
    if w == 0 {
        acc
    } else {
        popcount24(w.bitwise_and(w - 1), acc + 1)
    }

dense_chunk : U64, U64, U64, I32 -> I32
dense_chunk = |w, n, seed, acc|
    if w >= n {
        acc
    } else {
        a = ((w * 2654435761 + seed * 1013904223) // 16) % 16777216
        b = ((w * 2246822519 + seed * 668265263) // 16) % 16777216
        u = popcount24(a.bitwise_or(b), 0)
        inter = popcount24(a.bitwise_and(b), 0)
        dense_chunk(w + 1, n, seed, mod_p(acc * 37 + u * 13 + inter))
    }

run_chunks : U64, I32 -> I32
run_chunks = |c, acc|
    if c >= 8 {
        acc
    } else {
        sa = build_sparse(0, 128, 0, (c * 7 + 3).to_i32_wrap(), [])
        sb = build_sparse(0, 128, 0, (c * 11 + 5).to_i32_wrap(), [])
        (uc, ic) = union_sparse(sa, sb, 0, 0, 0, 0)
        d = dense_chunk(0, 256, c + 1, mod_p(acc * 31 + uc * 19 + ic))
        run_chunks(c + 1, d)
    }

main! : () => I32
main! = || run_chunks(0, 0)
