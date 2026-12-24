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

# MessagePack integer packing: positive fixint, negative fixint, uint8 (0xcc), uint16 (0xcd)
pack_int : List(I32), I32 -> List(I32)
pack_int = |buf, v|
    if v >= 0 and v < 128 {
        List.append(buf, v)
    } else if v >= -32 and v < 0 {
        List.append(buf, 256 + v)
    } else if v >= 128 and v < 256 {
        List.append(List.append(buf, 204), v)
    } else {
        av = if v < 0 { -v } else { v }
        b1 = List.append(buf, 205)
        b2 = List.append(b1, (av // 256) % 256)
        List.append(b2, av % 256)
    }

pack_record_fields : List(I32), I32, I32, I32 -> List(I32)
pack_record_fields = |buf, i, n, seed|
    if i >= n {
        buf
    } else {
        # Fixmap of 2 key-value pairs: 0x82
        b0 = List.append(buf, 130)
        b1 = pack_int(b0, i)
        val1 = ((seed * 41 + i * 17) % 600) - 30
        b2 = pack_int(b1, val1)
        b3 = pack_int(b2, i + 10)
        # Nested fixarray of 3 ints: 0x93
        b4 = List.append(b3, 147)
        b5 = pack_int(b4, (seed + i * 7) % 120)
        b6 = pack_int(b5, -((i * 5 + seed) % 30 + 1))
        b7 = pack_int(b6, (seed * 13 + i * 97) % 5000)
        pack_record_fields(b7, i + 1, n, seed + 11)
    }

# Recursive MessagePack scanner returning (next_pos, checksum)
scan_seq : List(I32), U64, I32, I32 -> (U64, I32)
scan_seq = |buf, pos, count, acc|
    if count <= 0 {
        (pos, acc)
    } else {
        (p2, acc2) = scan_val(buf, pos, acc)
        scan_seq(buf, p2, count - 1, acc2)
    }

scan_val : List(I32), U64, I32 -> (U64, I32)
scan_val = |buf, pos, acc| {
    tag = get_i(buf, pos)
    if tag < 128 {
        (pos + 1, norm_mod(acc * 31 + tag))
    } else if tag >= 224 {
        # Negative fixint (-32..-1)
        (pos + 1, norm_mod(acc * 31 + (tag - 256)))
    } else if tag >= 128 and tag < 144 {
        # Fixmap: 2 * count items
        pairs = tag - 128
        scan_seq(buf, pos + 1, pairs * 2, norm_mod(acc * 17 + pairs))
    } else if tag >= 144 and tag < 160 {
        # Fixarray: count items
        len = tag - 144
        scan_seq(buf, pos + 1, len, norm_mod(acc * 19 + len))
    } else if tag == 204 {
        (pos + 2, norm_mod(acc * 31 + get_i(buf, pos + 1)))
    } else {
        v = get_i(buf, pos + 1) * 256 + get_i(buf, pos + 2)
        (pos + 3, norm_mod(acc * 31 + v))
    }
}

run_packs : I32, I32 -> I32
run_packs = |r, acc|
    if r >= 25 {
        acc
    } else {
        n = 5 + (r % 6)
        # Outer fixarray 0x90 | n
        buf0 = List.append([], 144 + n)
        buf = pack_record_fields(buf0, 0, n, 23 + r * 37)
        (end_p, acc2) = scan_val(buf, 0, acc)
        ok = if end_p == List.len(buf) { 1 } else { 0 }
        run_packs(r + 1, norm_mod(acc2 * 31 + end_p.to_i32_wrap() + ok))
    }

main! = || run_packs(0, 73)
