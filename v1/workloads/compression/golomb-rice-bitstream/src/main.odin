package main

@(private)
fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
    return (h ~ v) * 0x0000_0100_0000_01b3
}

@(private)
fnv1a_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
    h := h_in
    for b in data {
        h = (h ~ u64(b)) * 0x0000_0100_0000_01b3
    }
    return h
}

@(private)
splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
    state^ += 0x9e37_79b9_7f4a_7c15
    z := state^
    z = (z ~ (z >> 30)) * 0xbf58_476d_1ce4_e5b9
    z = (z ~ (z >> 27)) * 0x94d0_49bb_1331_11eb
    return z ~ (z >> 31)
}

@(export)
benchmark :: proc "c" () -> u64 {
    NUM_BLOCKS :: 4
    BLOCK_LEN  :: 96
    TOTAL_LEN  :: NUM_BLOCKS * BLOCK_LEN

    signed_src: [TOTAL_LEN]i32 = ---
    mapped: [TOTAL_LEN]u32 = ---
    encoded: [2048]u8 = ---
    block_ks: [NUM_BLOCKS]u32 = ---

    rng: u64 = 0x5249_4345_434f_4445
    scales := [NUM_BLOCKS]u32{2, 8, 28, 96}

    // 1. Synthesize 4 blocks of geometrically decaying signed prediction residuals.
    for b := 0; b < NUM_BLOCKS; b += 1 {
        scale := scales[b]
        for i := 0; i < BLOCK_LEN; i += 1 {
            r0 := splitmix64(&rng)
            r1 := splitmix64(&rng)
            // Approximate geometric magnitude via leading-zero count + scaled remainder.
            lz := u32(0)
            x := u32(r0 | 1)
            for (x & 1) == 0 {
                lz += 1
                x >>= 1
            }
            mag := i32(lz * scale + (u32(r1 >> 16) % scale))
            idx := b * BLOCK_LEN + i
            signed_src[idx] = -mag if ((r0 & 2) != 0) else mag
            mapped[idx] = zigzag_encode(signed_src[idx])
        }
    }

    // 2. Encode each block with its optimal Rice parameter k.
    w := bit_writer_init(encoded[:])
    for b := 0; b < NUM_BLOCKS; b += 1 {
        start := b * BLOCK_LEN
        end := start + BLOCK_LEN
        k := choose_optimal_k(mapped[start:end])
        block_ks[b] = k
        if !bit_writer_write_bits(&w, k, 4) {
            return 0xdead_0001
        }
        if !bit_writer_write_bits(&w, u32(BLOCK_LEN), 12) {
            return 0xdead_0002
        }
        for i := start; i < end; i += 1 {
            if !rice_encode_u32(&w, mapped[i], k) {
                return 0xdead_0003
            }
        }
    }

    // Also encode an edge-case block (k=0, large quotient q=42, and k=7).
    edge_vals := [6]u32{0, 1, 42, 0, 513, 127}
    if !bit_writer_write_bits(&w, 0, 4) || !bit_writer_write_bits(&w, 3, 12) {
        return 0xdead_0004
    }
    for i := 0; i < 3; i += 1 {
        if !rice_encode_u32(&w, edge_vals[i], 0) {
            return 0xdead_0005
        }
    }
    if !bit_writer_write_bits(&w, 7, 4) || !bit_writer_write_bits(&w, 3, 12) {
        return 0xdead_0006
    }
    for i := 3; i < 6; i += 1 {
        if !rice_encode_u32(&w, edge_vals[i], 7) {
            return 0xdead_0007
        }
    }

    total_bits := w.total_bits
    if !bit_writer_flush(&w) {
        return 0xdead_0008
    }

    hash: u64 = 0xcbf2_9ce4_8422_2325
    hash = fnv1a_u64(hash, u64(w.byte_pos))
    hash = fnv1a_u64(hash, u64(total_bits))
    hash = fnv1a_bytes(hash, encoded[:w.byte_pos])

    // 3. Decode all blocks and verify exact round-trip reconstruction.
    rd := bit_reader_init(encoded[:w.byte_pos], total_bits)
    for b := 0; b < NUM_BLOCKS; b += 1 {
        k, ok_k := bit_reader_read_bits(&rd, 4)
        cnt, ok_c := bit_reader_read_bits(&rd, 12)
        if !ok_k || !ok_c || k != block_ks[b] || cnt != u32(BLOCK_LEN) {
            return 0xdead_0101
        }
        hash = fnv1a_u64(hash, u64(k))
        start := b * BLOCK_LEN
        for i := 0; i < BLOCK_LEN; i += 1 {
            u, ok_u := rice_decode_u32(&rd, k)
            if !ok_u {
                return 0xdead_0102
            }
            s := zigzag_decode(u)
            if s != signed_src[start + i] {
                return 0xdead_0103
            }
            hash = fnv1a_u64(hash, u64(u32(s)))
        }
    }

    // Verify edge-case blocks
    for blk := 0; blk < 2; blk += 1 {
        k, ok_k := bit_reader_read_bits(&rd, 4)
        cnt, ok_c := bit_reader_read_bits(&rd, 12)
        if !ok_k || !ok_c || cnt != 3 {
            return 0xdead_0104
        }
        base := blk * 3
        for i := 0; i < 3; i += 1 {
            v, ok_v := rice_decode_u32(&rd, k)
            if !ok_v || v != edge_vals[base + i] {
                return 0xdead_0105
            }
            hash = fnv1a_u64(hash, u64(v))
        }
    }

    if rd.bits_read != total_bits {
        return 0xdead_0106
    }

    return hash
}
