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

add_err : List(I32), U64, I32 -> List(I32)
add_err = |buf, idx, delta| set_i32(buf, idx, get_i32(buf, idx) + delta)

build_grad : U64, U64, List(I32) -> List(I32)
build_grad = |i, n, acc|
    if i >= n {
        acc
    } else {
        x = (i % 64).to_i32_wrap()
        y = (i // 64).to_i32_wrap()
        v = (x * 2 + y * 2 + ((x * y) // 32)) % 256
        build_grad(i + 1, n, List.append(acc, v * 16))
    }

quantize4 : I32 -> I32
quantize4 = |v| {
    clamped = if v < 0 { 0 } else if v > 4080 { 4080 } else { v }
    lvl = (clamped + 680) // 1360
    if lvl > 3 { 3 } else { lvl }
}

dither_row : List(I32), U64, U64, I32 -> (List(I32), I32)
dither_row = |buf, y, x, acc|
    if x >= 64 {
        (buf, acc)
    } else {
        idx = y * 64 + x
        old_v = get_i32(buf, idx)
        q = quantize4(old_v)
        new_v = q * 1360
        err = old_v - new_v
        b1 = set_i32(buf, idx, new_v)
        b2 = if x + 1 < 64 { add_err(b1, idx + 1, (err * 7) // 16) } else { b1 }
        b3 = if y + 1 < 64 and x > 0 { add_err(b2, idx + 63, (err * 3) // 16) } else { b2 }
        b4 = if y + 1 < 64 { add_err(b3, idx + 64, (err * 5) // 16) } else { b3 }
        b5 = if y + 1 < 64 and x + 1 < 64 { add_err(b4, idx + 65, err // 16) } else { b4 }
        dither_row(b5, y, x + 1, mod_p(acc * 13 + q + 1))
    }

dither_all : List(I32), U64, I32 -> I32
dither_all = |buf, y, acc|
    if y >= 64 {
        acc
    } else {
        (nbuf, nacc) = dither_row(buf, y, 0, acc)
        dither_all(nbuf, y + 1, nacc)
    }

main! : () => I32
main! = || {
    buf = build_grad(0, 4096, [])
    dither_all(buf, 0, 0)
}
