app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { 0 - x } else { x }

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

# State per box: x, y, vx, vy (stride 4), half-size = 40, arena [0, 1000]
build_boxes : U64, U64, List(I32) -> List(I32)
build_boxes = |i, n, acc|
    if i >= n {
        acc
    } else {
        ii = i.to_i32_wrap()
        x = 60 + ((ii * 137) % 880)
        y = 60 + ((ii * 211 + 43) % 880)
        vx = ((ii * 37 + 13) % 41) - 20
        vy = ((ii * 53 + 7) % 41) - 20
        b1 = List.append(List.append(acc, x), y)
        build_boxes(i + 1, n, List.append(List.append(b1, vx), vy))
    }

integrate_walls : List(I32), U64, U64 -> List(I32)
integrate_walls = |st, i, n|
    if i >= n {
        st
    } else {
        b = i * 4
        x0 = get_i32(st, b) + get_i32(st, b + 2)
        y0 = get_i32(st, b + 1) + get_i32(st, b + 3)
        vx0 = get_i32(st, b + 2)
        vy0 = get_i32(st, b + 3)
        (x1, vx1) = if x0 < 40 { (40, abs_i32(vx0)) } else if x0 > 960 { (960, 0 - abs_i32(vx0)) } else { (x0, vx0) }
        (y1, vy1) = if y0 < 40 { (40, abs_i32(vy0)) } else if y0 > 960 { (960, 0 - abs_i32(vy0)) } else { (y0, vy0) }
        st1 = set_i32(set_i32(set_i32(set_i32(st, b, x1), b + 1, y1), b + 2, vx1), b + 3, vy1)
        integrate_walls(st1, i + 1, n)
    }

resolve_pair : List(I32), U64, U64, I32 -> (List(I32), I32)
resolve_pair = |st, i, j, hits| {
    bi = i * 4
    bj = j * 4
    xi = get_i32(st, bi)
    yi = get_i32(st, bi + 1)
    xj = get_i32(st, bj)
    yj = get_i32(st, bj + 1)
    ox = 80 - abs_i32(xj - xi)
    oy = 80 - abs_i32(yj - yi)
    if ox > 0 and oy > 0 {
        if ox < oy {
            push = ox // 2 + 1
            dir = if xj >= xi { 1 } else { -1 }
            vxi = get_i32(st, bi + 2)
            vxj = get_i32(st, bj + 2)
            s1 = set_i32(set_i32(st, bi, xi - dir * push), bj, xj + dir * push)
            s2 = set_i32(set_i32(s1, bi + 2, vxj), bj + 2, vxi)
            (s2, hits + 1)
        } else {
            push = oy // 2 + 1
            dir = if yj >= yi { 1 } else { -1 }
            vyi = get_i32(st, bi + 3)
            vyj = get_i32(st, bj + 3)
            s1 = set_i32(set_i32(st, bi + 1, yi - dir * push), bj + 1, yj + dir * push)
            s2 = set_i32(set_i32(s1, bi + 3, vyj), bj + 3, vyi)
            (s2, hits + 1)
        }
    } else {
        (st, hits)
    }
}

collide_j : List(I32), U64, U64, U64, I32 -> (List(I32), I32)
collide_j = |st, i, j, n, hits|
    if j >= n {
        (st, hits)
    } else {
        (st2, h2) = resolve_pair(st, i, j, hits)
        collide_j(st2, i, j + 1, n, h2)
    }

collide_all : List(I32), U64, U64, I32 -> (List(I32), I32)
collide_all = |st, i, n, hits|
    if i >= n {
        (st, hits)
    } else {
        (st2, h2) = collide_j(st, i, i + 1, n, hits)
        collide_all(st2, i + 1, n, h2)
    }

sim_ticks : List(I32), U64, I32 -> I32
sim_ticks = |st, t, acc|
    if t >= 32 {
        acc
    } else {
        st1 = integrate_walls(st, 0, 24)
        (st2, hits) = collide_all(st1, 0, 24, 0)
        nacc = mod_p(acc * 31 + hits * 17 + get_i32(st2, (t % 24) * 4))
        sim_ticks(st2, t + 1, nacc)
    }

main! : () => I32
main! = || sim_ticks(build_boxes(0, 24, []), 0, 0)
