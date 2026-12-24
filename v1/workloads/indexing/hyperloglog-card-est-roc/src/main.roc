app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i32 : List(I32), U64, I32 -> List(I32)
set_i32 = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : U64, U64, List(I32) -> List(I32)
make_zeros = |i, n, acc|
    if i >= n { acc } else { make_zeros(i + 1, n, List.append(acc, 0)) }

mix32 : U64 -> U64
mix32 = |x| {
    a = (x.bitwise_xor(x // 65536) * 73244475) % 4294967296
    b = (a.bitwise_xor(a // 65536) * 73244475) % 4294967296
    b.bitwise_xor(b // 65536)
}

clz26 : U64, I32 -> I32
clz26 = |w, bits|
    if bits >= 26 or w >= 33554432 {
        bits + 1
    } else {
        clz26(w * 2, bits + 1)
    }

ingest : U64, U64, List(I32) -> List(I32)
ingest = |i, n, regs|
    if i >= n {
        regs
    } else {
        key = (i * 17 + (i // 3) * 5) % 1800
        h = mix32(key + 101)
        bucket = h % 64
        rem = (h // 64) % 67108864
        rho = clz26(rem, 0)
        cur = get_i32(regs, bucket)
        nregs = if rho > cur { set_i32(regs, bucket, rho) } else { regs }
        ingest(i + 1, n, nregs)
    }

pow2_inv_scaled : I32 -> I64
pow2_inv_scaled = |r|
    if r <= 0 {
        1048576
    } else if r >= 20 {
        1
    } else {
        pow2_inv_scaled(r - 1) // 2
    }

harmonic_sum : List(I32), U64, I64, I32 -> (I64, I32)
harmonic_sum = |regs, i, hsum, zcnt|
    if i >= 64 {
        (hsum, zcnt)
    } else {
        r = get_i32(regs, i)
        nz = if r == 0 { zcnt + 1 } else { zcnt }
        harmonic_sum(regs, i + 1, hsum + pow2_inv_scaled(r), nz)
    }

main! : () => I32
main! = || {
    regs = ingest(0, 3200, make_zeros(0, 64, []))
    (hsum, zcnt) = harmonic_sum(regs, 0, 0, 0)
    alpha_m2 : I64
    alpha_m2 = 2905000
    est = (alpha_m2 * 1048576) // hsum
    mod_p((est % 16777213).to_i32_wrap() * 17 + zcnt)
}
