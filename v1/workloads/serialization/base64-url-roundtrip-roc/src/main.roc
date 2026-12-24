app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

# URL-safe Base64 alphabet: A-Z (0..25), a-z (26..51), 0-9 (52..61), '-' (62), '_' (63)
b64_enc_char : I32 -> I32
b64_enc_char = |v|
    if v < 26 { 65 + v }
    else if v < 52 { 97 + (v - 26) }
    else if v < 62 { 48 + (v - 52) }
    else if v == 62 { 45 }
    else { 95 }

b64_dec_char : I32 -> I32
b64_dec_char = |c|
    if c >= 65 and c <= 90 { c - 65 }
    else if c >= 97 and c <= 122 { c - 97 + 26 }
    else if c >= 48 and c <= 57 { c - 48 + 52 }
    else if c == 45 { 62 }
    else if c == 95 { 63 }
    else { 0 }

make_frame : I32, I32, I32, List(I32) -> List(I32)
make_frame = |i, n, seed, xs|
    if i >= n {
        xs
    } else {
        b = ((seed * 73 + i * 199 + i * i * 7) % 256 + 256) % 256
        make_frame(i + 1, n, seed, List.append(xs, b))
    }

b64_encode_loop : List(I32), U64, U64, List(I32) -> List(I32)
b64_encode_loop = |src, i, n, out|
    if i >= n {
        out
    } else {
        b0 = get_i(src, i)
        rem = n - i
        if rem >= 3 {
            b1 = get_i(src, i + 1)
            b2 = get_i(src, i + 2)
            t = b0 * 65536 + b1 * 256 + b2
            o1 = List.append(out, b64_enc_char((t // 262144) % 64))
            o2 = List.append(o1, b64_enc_char((t // 4096) % 64))
            o3 = List.append(o2, b64_enc_char((t // 64) % 64))
            o4 = List.append(o3, b64_enc_char(t % 64))
            b64_encode_loop(src, i + 3, n, o4)
        } else if rem == 2 {
            b1 = get_i(src, i + 1)
            t = b0 * 65536 + b1 * 256
            o1 = List.append(out, b64_enc_char((t // 262144) % 64))
            o2 = List.append(o1, b64_enc_char((t // 4096) % 64))
            o3 = List.append(o2, b64_enc_char((t // 64) % 64))
            List.append(o3, 61)
        } else {
            t = b0 * 65536
            o1 = List.append(out, b64_enc_char((t // 262144) % 64))
            o2 = List.append(o1, b64_enc_char((t // 4096) % 64))
            o3 = List.append(o2, 61)
            List.append(o3, 61)
        }
    }

b64_decode_loop : List(I32), U64, U64, List(I32) -> List(I32)
b64_decode_loop = |enc, i, n, out|
    if i + 3 >= n {
        out
    } else {
        c0 = get_i(enc, i)
        c1 = get_i(enc, i + 1)
        c2 = get_i(enc, i + 2)
        c3 = get_i(enc, i + 3)
        t = b64_dec_char(c0) * 262144 + b64_dec_char(c1) * 4096 + b64_dec_char(c2) * 64 + b64_dec_char(c3)
        o1 = List.append(out, (t // 65536) % 256)
        o2 = if c2 != 61 { List.append(o1, (t // 256) % 256) } else { o1 }
        o3 = if c3 != 61 { List.append(o2, t % 256) } else { o2 }
        b64_decode_loop(enc, i + 4, n, o3)
    }

verify_roundtrip : List(I32), List(I32), U64, I32 -> I32
verify_roundtrip = |orig, dec, i, acc|
    if i >= List.len(orig) {
        acc
    } else {
        a = get_i(orig, i)
        b = get_i(dec, i)
        diff = if a == b { 0 } else { 100000 }
        verify_roundtrip(orig, dec, i + 1, norm_mod(acc * 31 + b + diff))
    }

run_frames : I32, I32 -> I32
run_frames = |f, acc|
    if f >= 30 {
        acc
    } else {
        flen = 45 + (f % 17)
        raw = make_frame(0, flen, 31 + f * 41, [])
        enc = b64_encode_loop(raw, 0, List.len(raw), [])
        dec = b64_decode_loop(enc, 0, List.len(enc), [])
        len_ok = if List.len(raw) == List.len(dec) { 1 } else { 99999 }
        acc2 = verify_roundtrip(raw, dec, 0, norm_mod(acc + len_ok + List.len(enc).to_i32_wrap()))
        run_frames(f + 1, acc2)
    }

main! = || run_frames(0, 71)
