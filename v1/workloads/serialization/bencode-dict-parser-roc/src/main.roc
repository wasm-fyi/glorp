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

# Append ASCII decimal digits of non-negative integer
append_uint_digits : List(I32), I32 -> List(I32)
append_uint_digits = |buf, v|
    if v < 10 {
        List.append(buf, 48 + v)
    } else {
        List.append(append_uint_digits(buf, v // 10), 48 + (v % 10))
    }

emit_bint : List(I32), I32 -> List(I32)
emit_bint = |buf, v| {
    b1 = List.append(buf, 105) # 'i'
    b2 = if v < 0 { append_uint_digits(List.append(b1, 45), -v) } else { append_uint_digits(b1, v) }
    List.append(b2, 101) # 'e'
}

emit_bstr : List(I32), I32, I32 -> List(I32)
emit_bstr = |buf, len, seed| {
    b1 = List.append(append_uint_digits(buf, len), 58) # ':'
    emit_bytes(b1, 0, len, seed)
}

emit_bytes : List(I32), I32, I32, I32 -> List(I32)
emit_bytes = |buf, i, len, seed|
    if i >= len {
        buf
    } else {
        emit_bytes(List.append(buf, 97 + ((seed + i * 7) % 26)), i + 1, len, seed)
    }

build_bencode_frame : I32, I32, List(I32) -> List(I32)
build_bencode_frame = |k, pairs, buf|
    if k >= pairs {
        List.append(buf, 101) # 'e'
    } else {
        # Dict key (bstr) + nested list of ints & strings
        b1 = emit_bstr(buf, 3 + (k % 3), k * 13 + 5)
        b2 = List.append(b1, 108) # 'l'
        b3 = emit_bint(b2, k * 137 - 400)
        b4 = emit_bstr(b3, 4 + (k % 5), k * 29 + 11)
        b5 = emit_bint(b4, k * k * 19 + 42)
        b6 = List.append(b5, 101) # 'e'
        build_bencode_frame(k + 1, pairs, b6)
    }

parse_digits : List(I32), U64, I32 -> (I32, U64)
parse_digits = |buf, pos, acc| {
    c = get_i(buf, pos)
    if c >= 48 and c <= 57 {
        parse_digits(buf, pos + 1, acc * 10 + (c - 48))
    } else {
        (acc, pos)
    }
}

sum_str_bytes : List(I32), U64, I32, I32 -> I32
sum_str_bytes = |buf, pos, rem, acc|
    if rem <= 0 { acc } else { sum_str_bytes(buf, pos + 1, rem - 1, norm_mod(acc * 31 + get_i(buf, pos))) }

parse_container : List(I32), U64, I32 -> (U64, I32)
parse_container = |buf, pos, acc|
    if get_i(buf, pos) == 101 {
        (pos + 1, acc)
    } else {
        (p2, acc2) = parse_bencode(buf, pos, acc)
        parse_container(buf, p2, acc2)
    }

parse_bencode : List(I32), U64, I32 -> (U64, I32)
parse_bencode = |buf, pos, acc| {
    c = get_i(buf, pos)
    if c == 105 {
        # Integer i...e
        neg = get_i(buf, pos + 1) == 45
        p_start = if neg { pos + 2 } else { pos + 1 }
        (mag, p_end) = parse_digits(buf, p_start, 0)
        val = if neg { -mag } else { mag }
        (p_end + 1, norm_mod(acc * 31 + val))
    } else if c == 108 or c == 100 {
        # List or Dict
        parse_container(buf, pos + 1, norm_mod(acc * 17 + c))
    } else {
        # Byte string <len>:<bytes>
        (slen, p_colon) = parse_digits(buf, pos, 0)
        p_data = p_colon + 1
        acc2 = sum_str_bytes(buf, p_data, slen, norm_mod(acc * 19 + slen))
        (p_data + slen.to_u64_wrap(), acc2)
    }
}

run_dicts : I32, I32 -> I32
run_dicts = |r, acc|
    if r >= 24 {
        acc
    } else {
        buf = build_bencode_frame(0, 5 + (r % 4), List.append([], 100)) # 'd'
        (end_p, acc2) = parse_bencode(buf, 0, acc)
        ok = if end_p == List.len(buf) { 1 } else { 0 }
        run_dicts(r + 1, norm_mod(acc2 * 31 + end_p.to_i32_wrap() + ok))
    }

main! = || run_dicts(0, 79)
