app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

get_at : List(I32), U64 -> I32
get_at = |xs, idx| match List.get(xs, idx) {
    Ok(v) => v
    Err(_) => 0
}

to_u64 : I32 -> U64
to_u64 = |x| I64.to_u64_wrap(I32.to_i64(x))

advances : List(I32)
advances = [10, 18, 16, 17, 15, 14, 19, 12, 9, 13, 18, 11, 24, 18, 19, 17, 19, 13, 15, 12, 18, 17, 25, 16, 17, 15, 10, 8, 14, 16, 20, 14]

kern_pair : I32, I32 -> I32
kern_pair = |prev, cur| {
    if prev < 0 or prev == 0 or cur == 0 {
        0
    } else if (prev == 1 or prev == 21) and (cur == 15 or cur == 5 or cur == 1) {
        -3
    } else if (prev == 20 or prev == 22) and (cur == 1 or cur == 15) {
        -4
    } else if ((prev * 7 + cur * 11) % 13) == 0 {
        -2
    } else if ((prev * 5 + cur * 3) % 17) == 0 {
        1
    } else {
        0
    }
}

layout_run : I32, I32, I32, I32, I32, I32, I32, I32 -> I32
layout_run = |i, n, prev, pen_x, pen_y, lines, max_x, acc| if i >= n {
    (acc + lines * 257 + max_x * 13 + pen_y) % mod_val
} else {
    glyph = if (i % 7) == 6 { 0 } else { ((i * 29 + prev * 5 + 3) % 31) + 1 }
    adv = get_at(advances, to_u64(glyph))
    k = kern_pair(prev, glyph)
    nx = pen_x + adv + k
    if nx > 420 and glyph != 0 {
        ny = pen_y + 24
        mx = if pen_x > max_x { pen_x } else { max_x }
        acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(ny + adv + glyph)) % I32.to_i64(mod_val))
        layout_run(i + 1, n, glyph, adv, ny, lines + 1, mx, acc2)
    } else {
        mx = if nx > max_x { nx } else { max_x }
        acc2 = I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(nx + pen_y + (k + 8))) % I32.to_i64(mod_val))
        layout_run(i + 1, n, glyph, nx, pen_y, lines, mx, acc2)
    }
}

main! = || {
    layout_run(0, 420, -1, 0, 20, 1, 0, 17)
}
