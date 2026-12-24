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

# Encode CBOR major type (0=uint, 4=array, 5=map) + unsigned argument into byte list
encode_head : List(I32), I32, I32 -> List(I32)
encode_head = |buf, major, val| {
    prefix = major * 32
    if val < 24 {
        List.append(buf, prefix + val)
    } else if val < 256 {
        List.append(List.append(buf, prefix + 24), val)
    } else {
        b1 = List.append(buf, prefix + 25)
        b2 = List.append(b1, (val // 256) % 256)
        List.append(b2, val % 256)
    }
}

encode_uint_array : List(I32), I32, I32, I32 -> List(I32)
encode_uint_array = |buf, i, n, seed|
    if i >= n {
        buf
    } else {
        v = ((seed * 37 + i * 251 + i * i * 13) % 4096 + 4096) % 4096
        encode_uint_array(encode_head(buf, 0, v), i + 1, n, seed)
    }

encode_map_entries : List(I32), I32, I32, I32 -> List(I32)
encode_map_entries = |buf, k, pairs, seed|
    if k >= pairs {
        buf
    } else {
        key = k * 3 + (seed % 17)
        b1 = encode_head(buf, 0, key)
        arr_len = (k % 5) + 2
        b2 = encode_head(b1, 4, arr_len)
        b3 = encode_uint_array(b2, 0, arr_len, seed + k * 19)
        encode_map_entries(b3, k + 1, pairs, seed)
    }

# Decode CBOR head -> (major, val, next_pos)
decode_head : List(I32), U64 -> (I32, I32, U64)
decode_head = |buf, pos| {
    ib = get_i(buf, pos)
    major = ib // 32
    ai = ib % 32
    if ai < 24 {
        (major, ai, pos + 1)
    } else if ai == 24 {
        (major, get_i(buf, pos + 1), pos + 2)
    } else {
        hi = get_i(buf, pos + 1)
        lo = get_i(buf, pos + 2)
        (major, hi * 256 + lo, pos + 3)
    }
}

decode_array_items : List(I32), U64, I32, I32 -> (U64, I32)
decode_array_items = |buf, pos, rem, acc|
    if rem <= 0 {
        (pos, acc)
    } else {
        (maj, val, p2) = decode_head(buf, pos)
        next_acc = norm_mod(acc * 31 + maj * 13 + val)
        decode_array_items(buf, p2, rem - 1, next_acc)
    }

decode_map_items : List(I32), U64, I32, I32 -> (U64, I32)
decode_map_items = |buf, pos, rem, acc|
    if rem <= 0 {
        (pos, acc)
    } else {
        (_km, kv, p1) = decode_head(buf, pos)
        (_am, alen, p2) = decode_head(buf, p1)
        (p3, acc2) = decode_array_items(buf, p2, alen, norm_mod(acc * 17 + kv))
        decode_map_items(buf, p3, rem - 1, acc2)
    }

run_frames : I32, I32 -> I32
run_frames = |f, acc|
    if f >= 24 {
        acc
    } else {
        pairs = 6 + (f % 5)
        buf0 = encode_head([], 5, pairs)
        buf = encode_map_entries(buf0, 0, pairs, 101 + f * 43)
        (maj, mlen, p1) = decode_head(buf, 0)
        (end_p, acc2) = decode_map_items(buf, p1, mlen, norm_mod(acc + maj * 7))
        ok = if end_p == List.len(buf) { 1 } else { 0 }
        run_frames(f + 1, norm_mod(acc2 * 31 + end_p.to_i32_wrap() + ok))
    }

main! = || run_frames(0, 61)
