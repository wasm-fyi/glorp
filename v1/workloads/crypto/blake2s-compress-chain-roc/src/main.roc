app [main!] { pf: platform "./platform/main.roc" }

get_u : List(U32), U64 -> U32
get_u = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_u : List(U32), U64, U32 -> List(U32)
set_u = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

rotr16 : U32 -> U32
rotr16 = |x| U32.bitwise_or(x // 65536, U32.times_wrap(x, 65536))

rotr12 : U32 -> U32
rotr12 = |x| U32.bitwise_or(x // 4096, U32.times_wrap(x, 1048576))

rotr8 : U32 -> U32
rotr8 = |x| U32.bitwise_or(x // 256, U32.times_wrap(x, 16777216))

rotr7 : U32 -> U32
rotr7 = |x| U32.bitwise_or(x // 128, U32.times_wrap(x, 33554432))

# Blake2s G quarter-round on indices (a, b, c, d) of 16-word work vector v
g_mix : List(U32), U64, U64, U64, U64, U32, U32 -> List(U32)
g_mix = |v, a, b, c, d, mx, my| {
    va0 = get_u(v, a)
    vb0 = get_u(v, b)
    vc0 = get_u(v, c)
    vd0 = get_u(v, d)

    va1 = U32.plus_wrap(U32.plus_wrap(va0, vb0), mx)
    vd1 = rotr16(U32.bitwise_xor(vd0, va1))
    vc1 = U32.plus_wrap(vc0, vd1)
    vb1 = rotr12(U32.bitwise_xor(vb0, vc1))

    va2 = U32.plus_wrap(U32.plus_wrap(va1, vb1), my)
    vd2 = rotr8(U32.bitwise_xor(vd1, va2))
    vc2 = U32.plus_wrap(vc1, vd2)
    vb2 = rotr7(U32.bitwise_xor(vb1, vc2))

    v1 = set_u(v, a, va2)
    v2 = set_u(v1, b, vb2)
    v3 = set_u(v2, c, vc2)
    set_u(v3, d, vd2)
}

msg_word : U32, U64, U64 -> U32
msg_word = |blk, r, idx| {
    perm = (idx + r * 3) % 16
    U32.plus_wrap(U32.times_wrap(U64.to_u32_wrap(perm) + 1, 2654435761), U32.times_wrap(blk, 374761393))
}

# 10 rounds of Blake2s column + diagonal G mixing
blake_rounds : U64, U32, List(U32) -> List(U32)
blake_rounds = |r, blk, v|
    if r >= 10 {
        v
    } else {
        # 4 column steps
        v1 = g_mix(v, 0, 4, 8, 12, msg_word(blk, r, 0), msg_word(blk, r, 1))
        v2 = g_mix(v1, 1, 5, 9, 13, msg_word(blk, r, 2), msg_word(blk, r, 3))
        v3 = g_mix(v2, 2, 6, 10, 14, msg_word(blk, r, 4), msg_word(blk, r, 5))
        v4 = g_mix(v3, 3, 7, 11, 15, msg_word(blk, r, 6), msg_word(blk, r, 7))
        # 4 diagonal steps
        v5 = g_mix(v4, 0, 5, 10, 15, msg_word(blk, r, 8), msg_word(blk, r, 9))
        v6 = g_mix(v5, 1, 6, 11, 12, msg_word(blk, r, 10), msg_word(blk, r, 11))
        v7 = g_mix(v6, 2, 7, 8, 13, msg_word(blk, r, 12), msg_word(blk, r, 13))
        v8 = g_mix(v7, 3, 4, 9, 14, msg_word(blk, r, 14), msg_word(blk, r, 15))
        blake_rounds(r + 1, blk, v8)
    }

# Feed-forward h[i] ^= v[i] ^ v[i+8]
xor_state : U64, List(U32), List(U32) -> List(U32)
xor_state = |i, h, v|
    if i >= 8 {
        h
    } else {
        nh = U32.bitwise_xor(get_u(h, i), U32.bitwise_xor(get_u(v, i), get_u(v, i + 8)))
        xor_state(i + 1, set_u(h, i, nh), v)
    }

init_v : List(U32), U32 -> List(U32)
init_v = |h, t| [
    get_u(h, 0), get_u(h, 1), get_u(h, 2), get_u(h, 3),
    get_u(h, 4), get_u(h, 5), get_u(h, 6), get_u(h, 7),
    1779033703, 3144134277, 1013904242, 2773480762,
    U32.bitwise_xor(1359893119, t), 2600822924, 528734635, 1541459225,
]

chain_blocks : U32, U32, List(U32) -> I32
chain_blocks = |blk, total, h|
    if blk >= total {
        fold_h(0, h, 0)
    } else {
        v0 = init_v(h, U32.times_wrap(blk + 1, 64))
        v1 = blake_rounds(0, blk, v0)
        h1 = xor_state(0, h, v1)
        chain_blocks(blk + 1, total, h1)
    }

fold_h : U64, List(U32), U32 -> I32
fold_h = |i, h, acc|
    if i >= 8 {
        U32.to_i32_wrap(acc % 16777213)
    } else {
        fold_h(i + 1, h, U32.bitwise_xor(U32.plus_wrap(U32.times_wrap(acc, 31), get_u(h, i)), get_u(h, i) // 256))
    }

main! = || {
    iv = [1779033703, 3144134277, 1013904242, 2773480762, 1359893119, 2600822924, 528734635, 1541459225]
    chain_blocks(0, 14, iv)
}
