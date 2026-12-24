app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# 8-symbol probability model with total M = 256 (M_BITS = 8):
# freqs: [80, 56, 40, 28, 20, 14, 10, 8] -> sum = 256
sym_freq : I32 -> U32
sym_freq = |s|
    if s == 0 { 80 }
    else if s == 1 { 56 }
    else if s == 2 { 40 }
    else if s == 3 { 28 }
    else if s == 4 { 20 }
    else if s == 5 { 14 }
    else if s == 6 { 10 }
    else { 8 }

sym_cdf : I32 -> U32
sym_cdf = |s|
    if s == 0 { 0 }
    else if s == 1 { 80 }
    else if s == 2 { 136 }
    else if s == 3 { 176 }
    else if s == 4 { 204 }
    else if s == 5 { 224 }
    else if s == 6 { 238 }
    else { 248 }

# Find symbol whose [cdf, cdf+freq) interval contains slot in [0, 256)
slot_to_sym : I32, U32 -> I32
slot_to_sym = |s, slot|
    if s >= 7 {
        7
    } else if slot < sym_cdf(s) + sym_freq(s) {
        s
    } else {
        slot_to_sym(s + 1, slot)
    }

# Renormalize rANS encoder state x before encoding symbol with frequency f
# L = 65536 (1<<16), b = 256 (byte renormalization)
renorm_enc : U32, U32, List(I32) -> (U32, List(I32))
renorm_enc = |x, x_max, bytes|
    if x < x_max {
        (x, bytes)
    } else {
        b = U32.to_i32_wrap(U32.bitwise_and(x, 255))
        renorm_enc(x // 256, x_max, List.append(bytes, b))
    }

# Encode symbol stream in reverse (rANS is LIFO)
rans_encode : I32, I32, U32, List(I32), I32 -> I32
rans_encode = |i, seed, x, bytes, acc|
    if i >= 240 {
        # Decode back all 240 symbols to verify state transitions
        rans_decode(0, x, List.len(bytes), bytes, acc)
    } else {
        ns = (seed * 131 + 47) % 1009
        sym = slot_to_sym(0, I32.to_u32_wrap(ns % 256))
        f = sym_freq(sym)
        c = sym_cdf(sym)
        # x_max = (L / M) * b * f = (65536 / 256) * 256 * f = 65536 * f
        x_max = f * 65536
        (x1, bytes1) = renorm_enc(x, x_max, bytes)
        x2 = (x1 // f) * 256 + (x1 % f) + c
        acc2 = (acc * 31 + sym + 1) % 16777213
        rans_encode(i + 1, ns, x2, bytes1, acc2)
    }

renorm_dec : U32, U64, List(I32) -> (U32, U64)
renorm_dec = |x, bp, bytes|
    if x >= 65536 or bp == 0 {
        (x, bp)
    } else {
        b = I32.to_u32_wrap(get_i(bytes, bp - 1))
        renorm_dec(x * 256 + b, bp - 1, bytes)
    }

rans_decode : I32, U32, U64, List(I32), I32 -> I32
rans_decode = |i, x, bp, bytes, acc|
    if i >= 240 {
        (acc * 31 + U32.to_i32_wrap(x % 16777213)) % 16777213
    } else {
        slot = U32.bitwise_and(x, 255)
        sym = slot_to_sym(0, slot)
        f = sym_freq(sym)
        c = sym_cdf(sym)
        x1 = f * (x // 256) + slot - c
        (x2, bp2) = renorm_dec(x1, bp, bytes)
        rans_decode(i + 1, x2, bp2, bytes, (acc * 31 + sym + 1) % 16777213)
    }

main! = || rans_encode(0, 29, 65536, [], 17) % 16777213
