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

zigzag_enc : I32 -> I32
zigzag_enc = |v| if v >= 0 { v * 2 } else { (-v) * 2 - 1 }

zigzag_dec : I32 -> I32
zigzag_dec = |u| if u % 2 == 0 { u // 2 } else { -((u + 1) // 2) }

encode_varint : List(I32), I32 -> List(I32)
encode_varint = |buf, v|
    if v < 128 {
        List.append(buf, v)
    } else {
        encode_varint(List.append(buf, (v % 128) + 128), v // 128)
    }

decode_varint : List(I32), U64, I32, I32 -> (I32, U64)
decode_varint = |buf, pos, mult, acc| {
    b = get_i(buf, pos)
    if b < 128 {
        (acc + b * mult, pos + 1)
    } else {
        decode_varint(buf, pos + 1, mult * 128, acc + (b - 128) * mult)
    }
}

append_bytes : List(I32), List(I32), U64 -> List(I32)
append_bytes = |dst, src, i|
    if i >= List.len(src) {
        dst
    } else {
        append_bytes(List.append(dst, get_i(src, i)), src, i + 1)
    }

# Encode submessage: field 1 (zigzag sint32), field 2 (uint32), field 3 (zigzag sint32)
encode_submsg : I32, I32 -> List(I32)
encode_submsg = |idx, seed| {
    v1 = ((seed * 19 + idx * 73) % 8000) - 4000
    v2 = (seed * 31 + idx * 97) % 16000
    v3 = ((seed * 13 - idx * 41) % 6000) - 3000
    b1 = encode_varint(encode_varint([], 1 * 8 + 0), zigzag_enc(v1))
    b2 = encode_varint(encode_varint(b1, 2 * 8 + 0), v2)
    encode_varint(encode_varint(b2, 3 * 8 + 0), zigzag_enc(v3))
}

encode_outer_fields : List(I32), I32, I32, I32 -> List(I32)
encode_outer_fields = |buf, i, count, seed|
    if i >= count {
        buf
    } else {
        sub = encode_submsg(i, seed)
        # Field 4, wire type 2 (length-delimited)
        b1 = encode_varint(buf, 4 * 8 + 2)
        b2 = encode_varint(b1, List.len(sub).to_i32_wrap())
        b3 = append_bytes(b2, sub, 0)
        encode_outer_fields(b3, i + 1, count, seed + 17)
    }

parse_submsg : List(I32), U64, U64, I32 -> I32
parse_submsg = |buf, pos, end_p, acc|
    if pos >= end_p {
        acc
    } else {
        (tag, p1) = decode_varint(buf, pos, 1, 0)
        fnum = tag // 8
        (raw, p2) = decode_varint(buf, p1, 1, 0)
        val = if fnum == 2 { raw } else { zigzag_dec(raw) }
        parse_submsg(buf, p2, end_p, norm_mod(acc * 31 + fnum * 11 + val))
    }

parse_outer : List(I32), U64, U64, I32 -> I32
parse_outer = |buf, pos, end_p, acc|
    if pos >= end_p {
        acc
    } else {
        (tag, p1) = decode_varint(buf, pos, 1, 0)
        wtype = tag % 8
        if wtype == 0 {
            (v, p2) = decode_varint(buf, p1, 1, 0)
            parse_outer(buf, p2, end_p, norm_mod(acc * 17 + v))
        } else {
            (slen, p2) = decode_varint(buf, p1, 1, 0)
            sub_end = p2 + slen.to_u64_wrap()
            acc2 = parse_submsg(buf, p2, sub_end, acc)
            parse_outer(buf, sub_end, end_p, acc2)
        }
    }

run_msgs : I32, I32 -> I32
run_msgs = |m, acc|
    if m >= 24 {
        acc
    } else {
        b0 = encode_varint(encode_varint([], 1 * 8 + 0), m * 101 + 7)
        buf = encode_outer_fields(b0, 0, 5, 53 + m * 29)
        acc2 = parse_outer(buf, 0, List.len(buf), acc)
        run_msgs(m + 1, acc2)
    }

main! = || run_msgs(0, 67)
