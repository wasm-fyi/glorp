app [main!] { pf: platform "./platform/main.roc" }

get_u : List(U32), U64 -> U32
get_u = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Castagnoli reversed polynomial 0x82F63B78 = 2197175160
crc_bits : I32, U32 -> U32
crc_bits = |b, c|
    if b >= 8 {
        c
    } else if U32.bitwise_and(c, 1) == 1 {
        crc_bits(b + 1, U32.bitwise_xor(c // 2, 2197175160))
    } else {
        crc_bits(b + 1, c // 2)
    }

build_table : U32, List(U32) -> List(U32)
build_table = |i, tbl|
    if i >= 256 {
        tbl
    } else {
        build_table(i + 1, List.append(tbl, crc_bits(0, i)))
    }

# Compute CRC-32C over one synthetic chunk of len bytes
crc_chunk : I32, I32, U32, U32, List(U32) -> U32
crc_chunk = |i, n, seed, crc, tbl|
    if i >= n {
        U32.bitwise_xor(crc, 4294967295)
    } else {
        ns = U32.plus_wrap(U32.times_wrap(seed, 1664525), 1013904223)
        byte = U32.bitwise_and(ns // 65536, 255)
        idx = U32.to_u64(U32.bitwise_and(U32.bitwise_xor(crc, byte), 255))
        ncrc = U32.bitwise_xor(crc // 256, get_u(tbl, idx))
        crc_chunk(i + 1, n, ns, ncrc, tbl)
    }

run_chunks : I32, List(U32), U32 -> I32
run_chunks = |c, tbl, acc|
    if c >= 16 {
        U32.to_i32_wrap(acc % 16777213)
    } else {
        seed = U32.plus_wrap(U32.times_wrap(I32.to_u32_wrap(c + 1), 2654435761), acc)
        chk = crc_chunk(0, 128, seed, 4294967295, tbl)
        run_chunks(c + 1, tbl, U32.bitwise_xor(U32.plus_wrap(U32.times_wrap(acc, 31), chk), chk // 65536))
    }

main! = || {
    tbl = build_table(0, [])
    run_chunks(0, tbl, 37)
}
