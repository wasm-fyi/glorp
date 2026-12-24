app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

relu6 : I32 -> I32
relu6 = |x| if x < 0 { 0 } else if x > 600 { 600 } else { x }

max2 : I32, I32 -> I32
max2 = |a, b| if a > b { a } else { b }

build_fmap : U64, U64, I32, List(I32) -> List(I32)
build_fmap = |i, n, ch, acc|
    if i >= n {
        acc
    } else {
        v = (((i.to_i32_wrap() * 31 + ch * 53 + 17) % 180) - 60)
        build_fmap(i + 1, n, ch, List.append(acc, v))
    }

conv3x3_at : List(I32), U64, U64, I32 -> I32
conv3x3_at = |fm, y, x, ch| {
    w0 = ((ch * 3 + 1) % 7) - 3
    w1 = ((ch * 5 + 2) % 7) - 3
    w2 = ((ch * 7 + 4) % 7) - 2
    r0 = y * 18
    r1 = (y + 1) * 18
    r2 = (y + 2) * 18
    s = get_i32(fm, r0 + x) * w0 + get_i32(fm, r0 + x + 1) * w1 + get_i32(fm, r0 + x + 2) * w0
        + get_i32(fm, r1 + x) * w1 + get_i32(fm, r1 + x + 1) * (w2 + 4) + get_i32(fm, r1 + x + 2) * w1
        + get_i32(fm, r2 + x) * w0 + get_i32(fm, r2 + x + 1) * w1 + get_i32(fm, r2 + x + 2) * w0
    relu6(s // 4)
}

pool_row : List(I32), U64, U64, I32, I32 -> I32
pool_row = |fm, py, px, ch, acc|
    if px >= 8 {
        acc
    } else {
        y = py * 2
        x = px * 2
        a = conv3x3_at(fm, y, x, ch)
        b = conv3x3_at(fm, y, x + 1, ch)
        c = conv3x3_at(fm, y + 1, x, ch)
        d = conv3x3_at(fm, y + 1, x + 1, ch)
        m = max2(max2(a, b), max2(c, d))
        pool_row(fm, py, px + 1, ch, mod_p(acc * 29 + m))
    }

pool_ch : List(I32), U64, I32, I32 -> I32
pool_ch = |fm, py, ch, acc|
    if py >= 8 {
        acc
    } else {
        pool_ch(fm, py + 1, ch, pool_row(fm, py, 0, ch, acc))
    }

run_channels : I32, I32 -> I32
run_channels = |ch, acc|
    if ch >= 8 {
        acc
    } else {
        fm = build_fmap(0, 324, ch, [])
        run_channels(ch + 1, pool_ch(fm, 0, ch, acc))
    }

main! : () => I32
main! = || run_channels(0, 0)
