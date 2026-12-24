app [main!] { pf: platform "./platform/main.roc" }

# 32-bit right rotation by 8: (x >> 8) | (x << 24)
rotr8 : U32 -> U32
rotr8 = |x| U32.bitwise_or(x // 256, U32.times_wrap(x, 16777216))

# 32-bit left rotation by 3: (x << 3) | (x >> 29)
rotl3 : U32 -> U32
rotl3 = |x| U32.bitwise_or(U32.times_wrap(x, 8), x // 536870912)

# Speck-64/128 ARX round function
speck_round : U32, U32, U32 -> (U32, U32)
speck_round = |x, y, k| {
    x1 = U32.bitwise_xor(U32.plus_wrap(rotr8(x), y), k)
    y1 = U32.bitwise_xor(rotl3(y), x1)
    (x1, y1)
}

# On-the-fly 27-round Speck-64/128 block cipher (4-word 128-bit key: k, l0, l1, l2)
speck_encrypt : U32, U32, U32, U32, U32, U32, U32 -> (U32, U32)
speck_encrypt = |r, x, y, k, l0, l1, l2|
    if r >= 27 {
        (x, y)
    } else {
        (nx, ny) = speck_round(x, y, k)
        (nl, nk) = speck_round(l0, k, r)
        speck_encrypt(r + 1, nx, ny, nk, l1, l2, nl)
    }

# CTR-mode keystream XORed over synthetic 64-bit payload blocks
ctr_stream : U32, U32, U32, U32 -> I32
ctr_stream = |ctr, total, payload, acc|
    if ctr >= total {
        U32.to_i32_wrap(acc % 16777213)
    } else {
        (ks_hi, ks_lo) = speck_encrypt(
            0,
            286331153,
            ctr,
            50462976,
            185207048,
            319951120,
            454695192,
        )
        p1 = U32.plus_wrap(U32.times_wrap(payload, 1664525), 1013904223)
        p2 = U32.plus_wrap(U32.times_wrap(p1, 1664525), 1013904223)
        c1 = U32.bitwise_xor(p1, ks_hi)
        c2 = U32.bitwise_xor(p2, ks_lo)
        acc2 = U32.plus_wrap(U32.times_wrap(acc, 31), U32.bitwise_xor(c1, c2))
        ctr_stream(ctr + 1, total, p2, acc2)
    }

main! = || ctr_stream(0, 200, 998244353, 23)
