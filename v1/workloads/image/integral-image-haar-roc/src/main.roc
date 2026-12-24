app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

build_sat_row : U64, U64, I32, List(I32) -> List(I32)
build_sat_row = |y, x, row_sum, sat|
    if x >= 65 {
        sat
    } else if y == 0 or x == 0 {
        build_sat_row(y, x + 1, row_sum, List.append(sat, 0))
    } else {
        px = ((x * 13 + y * 29 + (x * y) % 37) % 256).to_i32_wrap()
        nrs = row_sum + px
        above = get_i32(sat, (y - 1) * 65 + x)
        build_sat_row(y, x + 1, nrs, List.append(sat, above + nrs))
    }

build_sat : U64, List(I32) -> List(I32)
build_sat = |y, sat|
    if y >= 65 {
        sat
    } else {
        build_sat(y + 1, build_sat_row(y, 0, 0, sat))
    }

rect_sum : List(I32), U64, U64, U64, U64 -> I32
rect_sum = |sat, x0, y0, x1, y1|
    get_i32(sat, y1 * 65 + x1) - get_i32(sat, y0 * 65 + x1) - get_i32(sat, y1 * 65 + x0) + get_i32(sat, y0 * 65 + x0)

eval_scale_x : List(I32), U64, U64, U64, I32 -> I32
eval_scale_x = |sat, sz, y, x, acc|
    if x + sz > 64 {
        acc
    } else {
        half = sz // 2
        left = rect_sum(sat, x, y, x + half, y + sz)
        right = rect_sum(sat, x + half, y, x + sz, y + sz)
        top = rect_sum(sat, x, y, x + sz, y + half)
        bot = rect_sum(sat, x, y + half, x + sz, y + sz)
        resp = (left - right) + (top - bot)
        eval_scale_x(sat, sz, y, x + 2, mod_p(acc * 31 + resp))
    }

eval_scale_y : List(I32), U64, U64, I32 -> I32
eval_scale_y = |sat, sz, y, acc|
    if y + sz > 64 {
        acc
    } else {
        eval_scale_y(sat, sz, y + 2, eval_scale_x(sat, sz, y, 0, acc))
    }

main! : () => I32
main! = || {
    sat = build_sat(0, [])
    a1 = eval_scale_y(sat, 4, 0, 0)
    a2 = eval_scale_y(sat, 8, 0, a1)
    eval_scale_y(sat, 16, 0, a2)
}
