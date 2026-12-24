app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

build_img : U64, U64, List(I32) -> List(I32)
build_img = |i, n, acc|
    if i >= n {
        acc
    } else {
        x = (i % 64).to_i32_wrap()
        y = (i // 64).to_i32_wrap()
        v = ((x * 11 + y * 23 + (x * y) // 7 + 19) % 256)
        build_img(i + 1, n, List.append(acc, v))
    }

h_row : List(I32), U64, U64, I32, List(I32) -> List(I32)
h_row = |img, base, x, win, out|
    if x >= 64 {
        out
    } else {
        add_x = if x + 2 < 64 { x + 2 } else { 63 }
        sub_x = if x >= 3 { x - 3 } else { 0 }
        nwin = if x == 0 {
            get_i32(img, base) * 3 + get_i32(img, base + 1) + get_i32(img, base + 2)
        } else {
            win + get_i32(img, base + add_x) - get_i32(img, base + sub_x)
        }
        h_row(img, base, x + 1, nwin, List.append(out, nwin // 5))
    }

h_pass : List(I32), U64, List(I32) -> List(I32)
h_pass = |img, y, out|
    if y >= 64 {
        out
    } else {
        h_pass(img, y + 1, h_row(img, y * 64, 0, 0, out))
    }

v_col : List(I32), U64, U64, I32, I32 -> I32
v_col = |tmp, x, y, win, acc|
    if y >= 64 {
        acc
    } else {
        add_y = if y + 2 < 64 { y + 2 } else { 63 }
        sub_y = if y >= 3 { y - 3 } else { 0 }
        nwin = if y == 0 {
            get_i32(tmp, x) * 3 + get_i32(tmp, 64 + x) + get_i32(tmp, 128 + x)
        } else {
            win + get_i32(tmp, add_y * 64 + x) - get_i32(tmp, sub_y * 64 + x)
        }
        blurred = nwin // 5
        nacc = mod_p(acc * 31 + blurred + (y.to_i32_wrap()))
        v_col(tmp, x, y + 1, nwin, nacc)
    }

v_pass : List(I32), U64, I32 -> I32
v_pass = |tmp, x, acc|
    if x >= 64 {
        acc
    } else {
        v_pass(tmp, x + 1, v_col(tmp, x, 0, 0, acc))
    }

main! : () => I32
main! = || {
    img = build_img(0, 4096, [])
    tmp = h_pass(img, 0, [])
    v_pass(tmp, 0, 0)
}
