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

min2 : I32, I32 -> I32
min2 = |a, b| if a < b { a } else { b }

max2 : I32, I32 -> I32
max2 = |a, b| if a > b { a } else { b }

orient : I32, I32, I32, I32, I32, I32 -> I32
orient = |ax, ay, bx, by, cx, cy| {
    v = I32.to_i64(bx - ax) * I32.to_i64(cy - ay) - I32.to_i64(by - ay) * I32.to_i64(cx - ax)
    if v > 0 { 1 } else if v < 0 { -1 } else { 0 }
}

on_seg : I32, I32, I32, I32, I32, I32 -> Bool
on_seg = |ax, ay, bx, by, px, py| {
    px >= min2(ax, bx) and px <= max2(ax, bx) and py >= min2(ay, by) and py <= max2(ay, by)
}

segs_intersect : I32, I32, I32, I32, I32, I32, I32, I32 -> Bool
segs_intersect = |ax, ay, bx, by, cx, cy, dx, dy| {
    if max2(ax, bx) < min2(cx, dx) or max2(cx, dx) < min2(ax, bx) or max2(ay, by) < min2(cy, dy) or max2(cy, dy) < min2(ay, by) {
        False
    } else {
        o1 = orient(ax, ay, bx, by, cx, cy)
        o2 = orient(ax, ay, bx, by, dx, dy)
        o3 = orient(cx, cy, dx, dy, ax, ay)
        o4 = orient(cx, cy, dx, dy, bx, by)
        if o1 != o2 and o3 != o4 {
            True
        } else if o1 == 0 and on_seg(ax, ay, bx, by, cx, cy) {
            True
        } else if o2 == 0 and on_seg(ax, ay, bx, by, dx, dy) {
            True
        } else if o3 == 0 and on_seg(cx, cy, dx, dy, ax, ay) {
            True
        } else if o4 == 0 and on_seg(cx, cy, dx, dy, bx, by) {
            True
        } else {
            False
        }
    }
}

build_segs : I32, I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
build_segs = |i, n, seed, x1, y1, x2, y2| if i >= n {
    (x1, y1, x2, y2)
} else {
    s1 = I64.to_i32_wrap((I32.to_i64(seed) * 1103515245 + 12345) % 2147483647)
    s2 = if s1 < 0 { -s1 } else { s1 }
    s3 = I64.to_i32_wrap((I32.to_i64(s2) * 1103515245 + 12345) % 2147483647)
    s4 = if s3 < 0 { -s3 } else { s3 }
    ax = s2 % 500
    ay = (s2 // 500) % 500
    bx = s4 % 500
    by = (s4 // 500) % 500
    build_segs(i + 1, n, s4, List.append(x1, ax), List.append(y1, ay), List.append(x2, bx), List.append(y2, by))
}

count_pairs : I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32 -> I32
count_pairs = |i, j, n, x1, y1, x2, y2, hits, acc| if i >= n {
    (acc + hits * 131) % mod_val
} else if j >= n {
    count_pairs(i + 1, i + 2, n, x1, y1, x2, y2, hits, acc)
} else {
    ui = to_u64(i)
    uj = to_u64(j)
    hit = segs_intersect(get_at(x1, ui), get_at(y1, ui), get_at(x2, ui), get_at(y2, ui), get_at(x1, uj), get_at(y1, uj), get_at(x2, uj), get_at(y2, uj))
    if hit {
        acc2 = (acc * 13 + i * 7 + j) % mod_val
        count_pairs(i, j + 1, n, x1, y1, x2, y2, hits + 1, acc2)
    } else {
        count_pairs(i, j + 1, n, x1, y1, x2, y2, hits, acc)
    }
}

main! = || {
    (x1, y1, x2, y2) = build_segs(0, 56, 61331, List.with_capacity(56), List.with_capacity(56), List.with_capacity(56), List.with_capacity(56))
    count_pairs(0, 1, 56, x1, y1, x2, y2, 0, 19)
}
