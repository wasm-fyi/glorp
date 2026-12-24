app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

clamp_i8 : I32 -> I32
clamp_i8 = |x| if x < -128 { -128 } else if x > 127 { 127 } else { x }

build_i8 : U64, U64, I32, List(I32) -> List(I32)
build_i8 = |i, n, seed, acc|
    if i >= n {
        acc
    } else {
        v = (((i.to_i32_wrap() * 43 + seed * 29 + 11) % 255) - 127)
        build_i8(i + 1, n, seed, List.append(acc, v))
    }

dot_k : List(I32), List(I32), U64, U64, U64, U64, I32 -> I32
dot_k = |a, b, row_a, col_b, k, cols_b, sum|
    if k >= 24 {
        sum
    } else {
        va = get_i32(a, row_a + k)
        vb = get_i32(b, k * cols_b + col_b)
        dot_k(a, b, row_a, col_b, k + 1, cols_b, sum + va * vb)
    }

gemm_cols : List(I32), List(I32), U64, U64, I32, I32 -> I32
gemm_cols = |a, b, r, c, acc_hash, zp|
    if c >= 16 {
        acc_hash
    } else {
        raw = dot_k(a, b, r * 24, c, 0, 16, 0)
        ch_mult = 17 + (c.to_i32_wrap() % 7) * 3
        requant = clamp_i8(((raw.to_i64() * ch_mult.to_i64()) // 4096).to_i32_wrap() + zp)
        gemm_cols(a, b, r, c + 1, mod_p(acc_hash * 31 + requant + 128), zp)
    }

gemm_rows : List(I32), List(I32), U64, I32, I32 -> I32
gemm_rows = |a, b, r, acc_hash, zp|
    if r >= 16 {
        acc_hash
    } else {
        gemm_rows(a, b, r + 1, gemm_cols(a, b, r, 0, acc_hash, zp), zp)
    }

run_layers : I32, I32 -> I32
run_layers = |layer, acc|
    if layer >= 8 {
        acc
    } else {
        a = build_i8(0, 384, layer * 3 + 1, [])
        b = build_i8(0, 384, layer * 5 + 2, [])
        run_layers(layer + 1, gemm_rows(a, b, 0, acc, (layer % 5) - 2))
    }

main! : () => I32
main! = || run_layers(0, 0)
