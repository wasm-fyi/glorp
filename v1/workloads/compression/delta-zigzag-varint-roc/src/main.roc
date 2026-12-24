app [main!] { pf: platform "./platform/main.roc" }

# ZigZag map signed delta -> unsigned integer
zigzag_enc : I32 -> U32
zigzag_enc = |d|
    if d >= 0 {
        U32.times_wrap(I32.to_u32_wrap(d), 2)
    } else {
        U32.minus_wrap(U32.times_wrap(I32.to_u32_wrap(0 - d), 2), 1)
    }

zigzag_dec : U32 -> I32
zigzag_dec = |z| {
    half = U32.to_i32_wrap(z // 2)
    if U32.bitwise_and(z, 1) == 0 { half } else { 0 - half - 1 }
}

# Pack U32 into LEB128 varint bytes and fold bytes + byte count into accumulator
pack_leb128 : U32, I32 -> I32
pack_leb128 = |v, acc| {
    lo = U32.to_i32_wrap(U32.bitwise_and(v, 127))
    rest = v // 128
    if rest == 0 {
        (acc * 31 + lo + 1) % 16777213
    } else {
        byte = lo + 128
        pack_leb128(rest, (acc * 31 + byte + 1) % 16777213)
    }
}

# Stream synthetic sensor readings with drift + jitter, delta+ZigZag+LEB128 encode and verify roundtrip
encode_series : I32, I32, I32, I32, I32, I32 -> I32
encode_series = |i, n, seed, prev, rec_prev, acc|
    if i >= n {
        (acc + rec_prev) % 16777213
    } else {
        ns = (seed * 1103 + 7919) % 65521
        # Monotonic trend with occasional negative dips and spikes
        step = if (ns % 19) == 0 {
            (ns % 4096) - 2048
        } else {
            (ns % 65) - 12
        }
        cur = prev + step
        delta = cur - prev
        zz = zigzag_enc(delta)
        acc1 = pack_leb128(zz, acc)
        # Verify ZigZag decode roundtrip
        dec = rec_prev + zigzag_dec(zz)
        err = if dec == cur { 0 } else { 1000 }
        encode_series(i + 1, n, ns, cur, dec, (acc1 + err) % 16777213)
    }

run_channels : I32, I32 -> I32
run_channels = |ch, acc|
    if ch >= 6 {
        acc
    } else {
        out = encode_series(0, 350, 97 + ch * 211, 10000, 10000, acc)
        run_channels(ch + 1, out)
    }

main! = || run_channels(0, 19) % 16777213
