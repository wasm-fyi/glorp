app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 65535
    }

set_i32 : List(I32), U64, I32 -> List(I32)
set_i32 = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zbuf : U64, U64, List(I32) -> List(I32)
make_zbuf = |i, n, acc|
    if i >= n { acc } else { make_zbuf(i + 1, n, List.append(acc, 65535)) }

edge_fn : I32, I32, I32, I32, I32, I32 -> I32
edge_fn = |ax, ay, bx, by, px, py| (px - ax) * (by - ay) - (py - ay) * (bx - ax)

min3 : I32, I32, I32 -> I32
min3 = |a, b, c| {
    m = if a < b { a } else { b }
    if m < c { m } else { c }
}

max3 : I32, I32, I32 -> I32
max3 = |a, b, c| {
    m = if a > b { a } else { b }
    if m > c { m } else { c }
}

raster_x : List(I32), I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32 -> List(I32)
raster_x = |zb, x, maxx, y, x0, y0, z0, x1, y1, z1, x2, y2, z2, area|
    if x > maxx {
        zb
    } else {
        w0 = edge_fn(x1, y1, x2, y2, x, y)
        w1 = edge_fn(x2, y2, x0, y0, x, y)
        w2 = edge_fn(x0, y0, x1, y1, x, y)
        nzb = if (w0 >= 0 and w1 >= 0 and w2 >= 0) or (w0 <= 0 and w1 <= 0 and w2 <= 0) {
            z = ((w0.to_i64() * z0.to_i64() + w1.to_i64() * z1.to_i64() + w2.to_i64() * z2.to_i64()) // area.to_i64()).to_i32_wrap()
            idx = (y * 48 + x).to_u64_wrap()
            if z < get_i32(zb, idx) { set_i32(zb, idx, z) } else { zb }
        } else {
            zb
        }
        raster_x(nzb, x + 1, maxx, y, x0, y0, z0, x1, y1, z1, x2, y2, z2, area)
    }

raster_y : List(I32), I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32, I32 -> List(I32)
raster_y = |zb, y, maxy, minx, maxx, x0, y0, z0, x1, y1, z1, x2, y2, z2, area|
    if y > maxy {
        zb
    } else {
        nzb = raster_x(zb, minx, maxx, y, x0, y0, z0, x1, y1, z1, x2, y2, z2, area)
        raster_y(nzb, y + 1, maxy, minx, maxx, x0, y0, z0, x1, y1, z1, x2, y2, z2, area)
    }

draw_tris : List(I32), I32 -> List(I32)
draw_tris = |zb, t|
    if t >= 24 {
        zb
    } else {
        x0 = (t * 17 + 3) % 44
        y0 = (t * 23 + 5) % 44
        x1 = (x0 + 6 + (t * 7) % 14) % 48
        y1 = (y0 + 3 + (t * 11) % 12) % 48
        x2 = (x0 + 2 + (t * 13) % 10) % 48
        y2 = (y0 + 7 + (t * 5) % 14) % 48
        z0 = 5000 + (t * 971) % 40000
        z1 = 5000 + (t * 733 + 3000) % 40000
        z2 = 5000 + (t * 521 + 7000) % 40000
        area = edge_fn(x0, y0, x1, y1, x2, y2)
        if area == 0 {
            draw_tris(zb, t + 1)
        } else {
            minx = min3(x0, x1, x2)
            maxx = max3(x0, x1, x2)
            miny = min3(y0, y1, y2)
            maxy = max3(y0, y1, y2)
            draw_tris(raster_y(zb, miny, maxy, minx, maxx, x0, y0, z0, x1, y1, z1, x2, y2, z2, area), t + 1)
        }
    }

hash_zbuf : List(I32), U64, I32 -> I32
hash_zbuf = |zb, i, acc|
    if i >= 2304 { acc } else { hash_zbuf(zb, i + 1, mod_p(acc * 29 + get_i32(zb, i))) }

main! : () => I32
main! = || {
    zb = draw_tris(make_zbuf(0, 2304, []), 0)
    hash_zbuf(zb, 0, 0)
}
