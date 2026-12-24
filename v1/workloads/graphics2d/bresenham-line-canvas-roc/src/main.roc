app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

set_at : List(I32), U64, I32 -> List(I32)
set_at = |xs, idx, val| match List.set(xs, idx, val) {
    Ok(ys) => ys
    Err(_) => xs
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { -x } else { x }

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

plot_aa : List(I32), I32, I32, I32 -> List(I32)
plot_aa = |fb, x, y, val| if x < 0 or x >= 64 or y < 0 or y >= 64 {
    fb
} else {
    u = to_u64(y * 64 + x)
    cur = get_at(fb, u) + val
    clamped = if cur > 255 { 255 } else { cur }
    set_at(fb, u, clamped)
}

bres_step : I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, List(I32) -> List(I32)
bres_step = |x, y, x1, y1, dx, dy, sx, sy, err, steps, fb| {
    fb1 = plot_aa(fb, x, y, 64)
    fb2 = plot_aa(fb1, x + 1, y, 24)
    if (x == x1 and y == y1) or steps >= 128 {
        fb2
    } else {
        e2 = err * 2
        (x2, err2) = if e2 > -dy { (x + sx, err - dy) } else { (x, err) }
        (y2, err3) = if e2 < dx { (y + sy, err2 + dx) } else { (y, err2) }
        bres_step(x2, y2, x1, y1, dx, dy, sx, sy, err3, steps + 1, fb2)
    }
}

draw_line : I32, I32, I32, I32, List(I32) -> List(I32)
draw_line = |x0, y0, x1, y1, fb| {
    dx = abs_i32(x1 - x0)
    dy = abs_i32(y1 - y0)
    sx = if x0 < x1 { 1 } else { -1 }
    sy = if y0 < y1 { 1 } else { -1 }
    bres_step(x0, y0, x1, y1, dx, dy, sx, sy, dx - dy, 0, fb)
}

draw_bundle : I32, I32, I32, List(I32) -> List(I32)
draw_bundle = |i, n, seed, fb| if i >= n {
    fb
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    x0 = s2 % 64
    y0 = (s2 // 64) % 64
    x1 = (s2 // 4096) % 64
    y1 = (i * 19 + 7) % 64
    fb2 = draw_line(x0, y0, x1, y1, fb)
    draw_bundle(i + 1, n, s2, fb2)
}

digest : U64, U64, List(I32), I32 -> I32
digest = |i, n, fb, acc| if i >= n {
    acc
} else {
    digest(i + 1, n, fb, I64.to_i32_wrap((I32.to_i64(acc) * 13 + I32.to_i64(get_at(fb, i))) % I32.to_i64(mod_val)))
}

main! = || {
    fb0 = init_zeros(0, 4096, List.with_capacity(4096))
    fb1 = draw_bundle(0, 40, 31991, fb0)
    digest(0, 4096, fb1, 17)
}
