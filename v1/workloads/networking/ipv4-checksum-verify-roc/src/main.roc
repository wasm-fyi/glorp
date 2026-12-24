app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

fold16 : U64 -> U64
fold16 = |s|
    if s < 65536 {
        s
    } else {
        fold16((s % 65536) + (s // 65536))
    }

hdr_word : U64, U64 -> U64
hdr_word = |pkt, w|
    if w == 0 {
        17664 + (pkt % 64)
    } else if w == 1 {
        40 + ((pkt * 13) % 1460)
    } else if w == 2 {
        (pkt * 257 + 19) % 65536
    } else if w == 3 {
        16384
    } else if w == 4 {
        (64 * 256) + (if pkt % 2 == 0 { 6 } else { 17 })
    } else if w == 5 {
        0
    } else {
        (pkt * 131 + w * 4099 + 1024) % 65536
    }

sum_words : U64, U64, U64, U64 -> U64
sum_words = |pkt, w, injected, acc|
    if w >= 10 {
        acc
    } else {
        word = if w == 5 { injected } else { hdr_word(pkt, w) }
        sum_words(pkt, w + 1, injected, acc + word)
    }

verify_batch : U64, U64, I32 -> I32
verify_batch = |pkt, n, acc|
    if pkt >= n {
        acc
    } else {
        raw = fold16(sum_words(pkt, 0, 0, 0))
        csum = 65535 - raw
        check = 65535 - fold16(sum_words(pkt, 0, csum, 0))
        ok = if check == 0 { 1 } else { 0 }
        nacc = mod_p(acc * 31 + csum.to_i32_wrap() * 3 + ok)
        verify_batch(pkt + 1, n, nacc)
    }

main! : () => I32
main! = || verify_batch(0, 512, 0)
