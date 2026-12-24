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

cos_tab : List(I32)
cos_tab = [100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38, 0, 38, 71, 92]

sin_tab : List(I32)
sin_tab = [0, 38, 71, 92, 100, 92, 71, 38, 0, -38, -71, -92, -100, -92, -71, -38]

cross2 : I32, I32, I32, I32, I32, I32 -> I64
cross2 = |ax, ay, bx, by, cx, cy| I32.to_i64(bx - ax) * I32.to_i64(cy - ay) - I32.to_i64(by - ay) * I32.to_i64(cx - ax)

pt_in_tri : I32, I32, I32, I32, I32, I32, I32, I32 -> Bool
pt_in_tri = |px, py, ax, ay, bx, by, cx, cy| {
    c1 = cross2(ax, ay, bx, by, px, py)
    c2 = cross2(bx, by, cx, cy, px, py)
    c3 = cross2(cx, cy, ax, ay, px, py)
    c1 >= 0 and c2 >= 0 and c3 >= 0
}

has_interior : I32, I32, I32, I32, I32, List(I32), List(I32), List(I32) -> Bool
has_interior = |k, n, ip, ic, inx, active, px, py| if k >= n {
    False
} else if k == ip or k == ic or k == inx or get_at(active, to_u64(k)) == 0 {
    has_interior(k + 1, n, ip, ic, inx, active, px, py)
} else {
    inside = pt_in_tri(
        get_at(px, to_u64(k)), get_at(py, to_u64(k)),
        get_at(px, to_u64(ip)), get_at(py, to_u64(ip)),
        get_at(px, to_u64(ic)), get_at(py, to_u64(ic)),
        get_at(px, to_u64(inx)), get_at(py, to_u64(inx))
    )
    if inside { True } else { has_interior(k + 1, n, ip, ic, inx, active, px, py) }
}

prev_active : I32, I32, List(I32) -> I32
prev_active = |i, n, active| {
    p = (i + n - 1) % n
    if get_at(active, to_u64(p)) == 1 { p } else { prev_active(p, n, active) }
}

next_active : I32, I32, List(I32) -> I32
next_active = |i, n, active| {
    nx = (i + 1) % n
    if get_at(active, to_u64(nx)) == 1 { nx } else { next_active(nx, n, active) }
}

find_ear : I32, I32, List(I32), List(I32), List(I32) -> I32
find_ear = |i, n, active, px, py| if i >= n {
    -1
} else if get_at(active, to_u64(i)) == 0 {
    find_ear(i + 1, n, active, px, py)
} else {
    ip = prev_active(i, n, active)
    inx = next_active(i, n, active)
    cr = cross2(get_at(px, to_u64(ip)), get_at(py, to_u64(ip)), get_at(px, to_u64(i)), get_at(py, to_u64(i)), get_at(px, to_u64(inx)), get_at(py, to_u64(inx)))
    if cr > 0 and !has_interior(0, n, ip, i, inx, active, px, py) {
        i
    } else {
        find_ear(i + 1, n, active, px, py)
    }
}

clip_all : I32, I32, List(I32), List(I32), List(I32), I64 -> I64
clip_all = |rem, n, active, px, py, area_acc| if rem <= 3 {
    area_acc
} else {
    ear = find_ear(0, n, active, px, py)
    if ear < 0 {
        area_acc
    } else {
        ip = prev_active(ear, n, active)
        inx = next_active(ear, n, active)
        cr = cross2(get_at(px, to_u64(ip)), get_at(py, to_u64(ip)), get_at(px, to_u64(ear)), get_at(py, to_u64(ear)), get_at(px, to_u64(inx)), get_at(py, to_u64(inx)))
        clip_all(rem - 1, n, set_at(active, to_u64(ear), 0), px, py, (area_acc + cr) % I32.to_i64(mod_val))
    }
}

build_poly : I32, I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
build_poly = |i, n, p, px, py, active| if i >= n {
    (px, py, active)
} else {
    r = if (i % 2) == 0 { 80 + (p * 5) % 25 } else { 45 + ((i * 7 + p * 3) % 20) }
    x = (r * get_at(cos_tab, to_u64(i % 16))) // 10
    y = (r * get_at(sin_tab, to_u64(i % 16))) // 10
    build_poly(i + 1, n, p, List.append(px, x), List.append(py, y), List.append(active, 1))
}

run_polys : I32, I32, I32 -> I32
run_polys = |p, np, acc| if p >= np {
    acc
} else {
    (px, py, active) = build_poly(0, 16, p, List.with_capacity(16), List.with_capacity(16), List.with_capacity(16))
    a = clip_all(16, 16, active, px, py, 0)
    run_polys(p + 1, np, I64.to_i32_wrap((I32.to_i64(acc) * 31 + a) % I32.to_i64(mod_val)))
}

main! = || {
    run_polys(0, 12, 23)
}
