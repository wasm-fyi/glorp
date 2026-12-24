app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

append_payload : U64, U64, U64, U64, List(I32) -> List(I32)
append_payload = |i, len, f, k0, acc|
    if i >= len {
        acc
    } else {
        plain = ((i * 29 + f * 17 + 41) % 256)
        keyb = ((k0 + (i % 4) * 53) % 256)
        masked = plain.bitwise_xor(keyb).to_i32_wrap()
        append_payload(i + 1, len, f, k0, List.append(acc, masked))
    }

build_frames : U64, U64, List(I32) -> List(I32)
build_frames = |f, n, buf|
    if f >= n {
        buf
    } else {
        plen = 16 + ((f * 37) % 140)
        k0 = (f * 73 + 19) % 256
        k1 = (k0 + 53) % 256
        k2 = (k0 + 106) % 256
        k3 = (k0 + 159) % 256
        b0 = (128 + (if f % 2 == 0 { 1 } else { 2 })).to_i32_wrap()
        b_hdr = if plen < 126 {
            List.append(List.append(buf, b0), (128 + plen).to_i32_wrap())
        } else {
            b1 = List.append(List.append(buf, b0), 254)
            List.append(List.append(b1, (plen // 256).to_i32_wrap()), (plen % 256).to_i32_wrap())
        }
        b_key = List.append(List.append(List.append(List.append(b_hdr, k0.to_i32_wrap()), k1.to_i32_wrap()), k2.to_i32_wrap()), k3.to_i32_wrap())
        build_frames(f + 1, n, append_payload(0, plen, f, k0, b_key))
    }

unmask_payload : List(I32), U64, U64, U64, U64, U64, U64, U64, I32 -> I32
unmask_payload = |buf, base, i, len, k0, k1, k2, k3, acc|
    if i >= len or base + i >= List.len(buf) {
        acc
    } else {
        b = get_i32(buf, base + i).to_u64_wrap()
        km = if i % 4 == 0 { k0 } else if i % 4 == 1 { k1 } else if i % 4 == 2 { k2 } else { k3 }
        unm = b.bitwise_xor(km).to_i32_wrap()
        unmask_payload(buf, base, i + 1, len, k0, k1, k2, k3, mod_p(acc * 31 + unm))
    }

parse_frames : List(I32), U64, I32 -> I32
parse_frames = |buf, pos, acc|
    if pos + 2 > List.len(buf) {
        acc
    } else {
        op = get_i32(buf, pos) % 16
        b1 = get_i32(buf, pos + 1)
        len7 = (b1 % 128).to_u64_wrap()
        (plen, kpos) = if len7 == 126 {
            (get_i32(buf, pos + 2).to_u64_wrap() * 256 + get_i32(buf, pos + 3).to_u64_wrap(), pos + 4)
        } else {
            (len7, pos + 2)
        }
        if kpos + 4 + plen > List.len(buf) {
            acc
        } else {
            k0 = get_i32(buf, kpos).to_u64_wrap()
            k1 = get_i32(buf, kpos + 1).to_u64_wrap()
            k2 = get_i32(buf, kpos + 2).to_u64_wrap()
            k3 = get_i32(buf, kpos + 3).to_u64_wrap()
            nacc = unmask_payload(buf, kpos + 4, 0, plen, k0, k1, k2, k3, mod_p(acc * 17 + op))
            parse_frames(buf, kpos + 4 + plen, nacc)
        }
    }

main! : () => I32
main! = || {
    buf = build_frames(0, 32, [])
    parse_frames(buf, 0, 0)
}
