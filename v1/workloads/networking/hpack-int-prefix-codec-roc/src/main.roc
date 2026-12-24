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

pow2 : U64 -> I32
pow2 = |k|
    if k == 4 { 16 } else if k == 5 { 32 } else if k == 6 { 64 } else { 128 }

encode_tail : List(I32), U64, I32 -> (List(I32), U64)
encode_tail = |buf, pos, rem|
    if rem < 128 {
        (set_i32(buf, pos, rem), pos + 1)
    } else {
        encode_tail(set_i32(buf, pos, (rem % 128) + 128), pos + 1, rem // 128)
    }

encode_hpack_int : List(I32), U64, I32, U64 -> (List(I32), U64)
encode_hpack_int = |buf, pos, val, pbits| {
    mask = pow2(pbits) - 1
    if val < mask {
        (set_i32(buf, pos, val), pos + 1)
    } else {
        encode_tail(set_i32(buf, pos, mask), pos + 1, val - mask)
    }
}

decode_tail : List(I32), U64, I32, I32 -> (I32, U64)
decode_tail = |buf, pos, acc, mult| {
    b = get_i32(buf, pos)
    nacc = acc + (b % 128) * mult
    if b < 128 {
        (nacc, pos + 1)
    } else {
        decode_tail(buf, pos + 1, nacc, mult * 128)
    }
}

decode_hpack_int : List(I32), U64, U64 -> (I32, U64)
decode_hpack_int = |buf, pos, pbits| {
    mask = pow2(pbits) - 1
    first = get_i32(buf, pos) % (mask + 1)
    if first < mask {
        (first, pos + 1)
    } else {
        decode_tail(buf, pos + 1, mask, 1)
    }
}

static_hdr_hash : I32 -> I32
static_hdr_hash = |idx|
    if idx == 1 { 101 } else if idx == 2 { 203 } else if idx == 4 { 307 } else if idx == 6 { 409 } else if idx <= 61 { idx * 37 + 11 } else { 19 }

run_codec : U64, List(I32), I32 -> I32
run_codec = |i, buf, acc|
    if i >= 512 {
        acc
    } else {
        pbits = 4 + (i % 4)
        val = ((i * 97 + 13) % 4000).to_i32_wrap()
        (nbuf, end_pos) = encode_hpack_int(buf, 0, val, pbits)
        (dec, dec_end) = decode_hpack_int(nbuf, 0, pbits)
        ok = if dec == val and dec_end == end_pos { 1 } else { 0 }
        st_h = static_hdr_hash((dec % 61) + 1)
        run_codec(i + 1, nbuf, mod_p(acc * 29 + dec + st_h + ok))
    }

main! : () => I32
main! = || run_codec(0, make_zeros(0, 16, []), 0)
