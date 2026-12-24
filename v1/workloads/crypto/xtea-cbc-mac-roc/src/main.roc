app [main!] { pf: platform "./platform/main.roc" }

key_word : U32 -> U32
key_word = |idx| {
    k = U32.bitwise_and(idx, 3)
    if k == 0 { 270544960 }
    else if k == 1 { 1432778632 }
    else if k == 2 { 2595012304 }
    else { 3757245976 }
}

# 32-round XTEA Feistel block encryption on (v0, v1)
xtea_rounds : I32, U32, U32, U32 -> (U32, U32)
xtea_rounds = |r, v0, v1, sum|
    if r <= 0 {
        (v0, v1)
    } else {
        # f(x) = ((x << 4) ^ (x >> 5)) + x
        f1 = U32.plus_wrap(U32.bitwise_xor(U32.times_wrap(v1, 16), v1 // 32), v1)
        k1 = U32.plus_wrap(sum, key_word(sum))
        nv0 = U32.plus_wrap(v0, U32.bitwise_xor(f1, k1))
        nsum = U32.plus_wrap(sum, 2654435769)
        f0 = U32.plus_wrap(U32.bitwise_xor(U32.times_wrap(nv0, 16), nv0 // 32), nv0)
        k2 = U32.plus_wrap(nsum, key_word(nsum // 2048))
        nv1 = U32.plus_wrap(v1, U32.bitwise_xor(f0, k2))
        xtea_rounds(r - 1, nv0, nv1, nsum)
    }

# CBC-MAC over N synthetic 64-bit blocks
cbc_mac : I32, I32, U32, U32, U32 -> (U32, U32)
cbc_mac = |i, n, state, c0, c1|
    if i >= n {
        (c0, c1)
    } else {
        s1 = U32.plus_wrap(U32.times_wrap(state, 1664525), 1013904223)
        s2 = U32.plus_wrap(U32.times_wrap(s1, 1664525), 1013904223)
        (nc0, nc1) = xtea_rounds(32, U32.bitwise_xor(c0, s1), U32.bitwise_xor(c1, s2), 0)
        cbc_mac(i + 1, n, s2, nc0, nc1)
    }

run_messages : I32, U32 -> I32
run_messages = |m, acc|
    if m >= 16 {
        U32.to_i32_wrap(acc % 16777213)
    } else {
        seed = U32.plus_wrap(U32.times_wrap(I32.to_u32_wrap(m + 1), 374761393), acc)
        (t0, t1) = cbc_mac(0, 16, seed, 0, 0)
        next_acc = U32.bitwise_xor(U32.plus_wrap(acc, t0), t1)
        run_messages(m + 1, next_acc)
    }

main! = || run_messages(0, 41)
