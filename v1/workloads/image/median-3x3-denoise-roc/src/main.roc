app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

cswap : I32, I32 -> (I32, I32)
cswap = |a, b| if a <= b { (a, b) } else { (b, a) }

median9 : I32, I32, I32, I32, I32, I32, I32, I32, I32 -> I32
median9 = |p0, p1, p2, p3, p4, p5, p6, p7, p8| {
    (a1, a2) = cswap(p1, p2)
    (a4, a5) = cswap(p4, p5)
    (a7, a8) = cswap(p7, p8)
    (b0, b1) = cswap(p0, a1)
    (b3, b4) = cswap(p3, a4)
    (b6, b7) = cswap(p6, a7)
    (c1, c2) = cswap(b1, a2)
    (c4, c5) = cswap(b4, a5)
    (c7, c8) = cswap(b7, a8)
    (_, d3) = cswap(b0, b3)
    (_, d6) = cswap(d3, b6)
    (e1, e4) = cswap(c1, c4)
    (e4b, _) = cswap(e4, c7)
    (_, f4) = cswap(e1, e4b)
    (g2, _) = cswap(c2, c5)
    (g2b, _) = cswap(g2, c8)
    (h1, h2) = cswap(d6, f4)
    (h2b, _) = cswap(h2, g2b)
    (_, med) = cswap(h1, h2b)
    med
}

build_noisy : U64, U64, List(I32) -> List(I32)
build_noisy = |i, n, acc|
    if i >= n {
        acc
    } else {
        x = (i % 48).to_i32_wrap()
        y = (i // 48).to_i32_wrap()
        h = (x * 73 + y * 137 + 29) % 31
        v = if h == 0 {
            0
        } else if h == 1 {
            255
        } else {
            (x * 3 + y * 5 + 40) % 256
        }
        build_noisy(i + 1, n, List.append(acc, v))
    }

denoise_row : List(I32), U64, U64, I32 -> I32
denoise_row = |img, y, x, acc|
    if x >= 47 {
        acc
    } else {
        r0 = (y - 1) * 48
        r1 = y * 48
        r2 = (y + 1) * 48
        m = median9(
            get_i32(img, r0 + x - 1), get_i32(img, r0 + x), get_i32(img, r0 + x + 1),
            get_i32(img, r1 + x - 1), get_i32(img, r1 + x), get_i32(img, r1 + x + 1),
            get_i32(img, r2 + x - 1), get_i32(img, r2 + x), get_i32(img, r2 + x + 1),
        )
        denoise_row(img, y, x + 1, mod_p(acc * 17 + m))
    }

denoise_all : List(I32), U64, I32 -> I32
denoise_all = |img, y, acc|
    if y >= 47 {
        acc
    } else {
        denoise_all(img, y + 1, denoise_row(img, y, 1, acc))
    }

main! : () => I32
main! = || {
    img = build_noisy(0, 2304, [])
    denoise_all(img, 1, 0)
}
