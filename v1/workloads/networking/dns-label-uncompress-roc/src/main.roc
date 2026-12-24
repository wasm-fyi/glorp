app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Synthetic DNS wire buffer:
# 0: 3 'c' 'o' 'm' 0                                (5 bytes, offset 0)
# 5: 7 'e' 'x' 'a' 'm' 'p' 'l' 'e' 0xC0 0           (10 bytes, offset 5)
# 15: 3 'w' 'w' 'w' 0xC0 5                          (6 bytes, offset 15)
# 21: 4 'm' 'a' 'i' 'l' 0xC0 5                      (7 bytes, offset 21)
# 28: 3 'a' 'p' 'i' 0xC0 15                         (6 bytes, offset 28)
# 34: 2 'v' '2' 0xC0 28                             (5 bytes, offset 34)
# 39: 3 'o' 'r' 'g' 0                               (5 bytes, offset 39)
# 44: 4 'd' 'o' 'c' 's' 0xC0 39                     (7 bytes, offset 44)
build_packet : () -> List(I32)
build_packet = || [
    3, 99, 111, 109, 0,
    7, 101, 120, 97, 109, 112, 108, 101, 192, 0,
    3, 119, 119, 119, 192, 5,
    4, 109, 97, 105, 108, 192, 5,
    3, 97, 112, 105, 192, 15,
    2, 118, 50, 192, 28,
    3, 111, 114, 103, 0,
    4, 100, 111, 99, 115, 192, 39,
]

hash_label : List(I32), U64, U64, I32 -> I32
hash_label = |pkt, pos, rem, acc|
    if rem == 0 or pos >= List.len(pkt) {
        acc
    } else {
        hash_label(pkt, pos + 1, rem - 1, mod_p(acc * 31 + get_i32(pkt, pos)))
    }

decode_name : List(I32), U64, U64, I32, I32 -> (I32, I32)
decode_name = |pkt, pos, jumps, labels, acc|
    if pos >= List.len(pkt) or jumps > 8 {
        (labels, acc)
    } else {
        b = get_i32(pkt, pos)
        if b == 0 {
            (labels, acc)
        } else if b >= 192 {
            if pos + 1 >= List.len(pkt) {
                (labels, acc)
            } else {
                lo = get_i32(pkt, pos + 1)
                target = ((b - 192) * 256 + lo).to_u64_wrap()
                decode_name(pkt, target, jumps + 1, labels, mod_p(acc * 13 + 7))
            }
        } else if b > 63 {
            (labels, acc)
        } else {
            len = b.to_u64_wrap()
            nacc = hash_label(pkt, pos + 1, len, mod_p(acc * 29 + b))
            decode_name(pkt, pos + 1 + len, jumps, labels + 1, nacc)
        }
    }

query_loop : List(I32), List(I32), U64, I32 -> I32
query_loop = |pkt, offsets, i, acc|
    if i >= 256 {
        acc
    } else {
        off = get_i32(offsets, i % 8).to_u64_wrap()
        (lbls, h) = decode_name(pkt, off, 0, 0, acc)
        query_loop(pkt, offsets, i + 1, mod_p(h * 17 + lbls))
    }

main! : () => I32
main! = || {
    pkt = build_packet()
    offsets = [0, 5, 15, 21, 28, 34, 39, 44]
    query_loop(pkt, offsets, 0, 0)
}
