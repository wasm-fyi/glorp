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

clamp : I32, I32, I32 -> I32
clamp = |v, lo, hi| if v < lo { lo } else if v > hi { hi } else { v }

wrap_pos : I32 -> I32
wrap_pos = |p| {
    r = p % 1000
    if r < 0 { r + 1000 } else { r }
}

init_boids : I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
init_boids = |i, n, px, py, vx, vy| if i >= n {
    (px, py, vx, vy)
} else {
    x = (i * 97 + 41) % 1000
    y = (i * 131 + 73) % 1000
    dx = ((i * 17 + 5) % 21) - 10
    dy = ((i * 23 + 9) % 21) - 10
    init_boids(i + 1, n, List.append(px, x), List.append(py, y), List.append(vx, dx), List.append(vy, dy))
}

steer_j : I32, I32, I32, I32, I32, List(I32), List(I32), List(I32), List(I32), I32, I32, I32, I32, I32, I32, I32 -> (I32, I32, I32, I32, I32, I32, I32)
steer_j = |j, n, i, xi, yi, px, py, vx, vy, sx, sy, ax, ay, cx, cy, cnt| if j >= n {
    (sx, sy, ax, ay, cx, cy, cnt)
} else if i == j {
    steer_j(j + 1, n, i, xi, yi, px, py, vx, vy, sx, sy, ax, ay, cx, cy, cnt)
} else {
    uj = to_u64(j)
    xj = get_at(px, uj)
    yj = get_at(py, uj)
    dx = xi - xj
    dy = yi - yj
    d2 = dx * dx + dy * dy
    if d2 < 22500 {
        (sx2, sy2) = if d2 < 2500 { (sx + dx, sy + dy) } else { (sx, sy) }
        steer_j(j + 1, n, i, xi, yi, px, py, vx, vy, sx2, sy2, ax + get_at(vx, uj), ay + get_at(vy, uj), cx + xj, cy + yj, cnt + 1)
    } else {
        steer_j(j + 1, n, i, xi, yi, px, py, vx, vy, sx, sy, ax, ay, cx, cy, cnt)
    }
}

step_boids : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
step_boids = |i, n, px, py, vx, vy, npx, npy, nvx, nvy| if i >= n {
    (npx, npy, nvx, nvy)
} else {
    u = to_u64(i)
    xi = get_at(px, u)
    yi = get_at(py, u)
    vxi = get_at(vx, u)
    vyi = get_at(vy, u)
    (sx, sy, ax, ay, cx, cy, cnt) = steer_j(0, n, i, xi, yi, px, py, vx, vy, 0, 0, 0, 0, 0, 0, 0)
    (dvx, dvy) = if cnt > 0 {
        align_x = ((ax // cnt) - vxi) // 4
        align_y = ((ay // cnt) - vyi) // 4
        coh_x = ((cx // cnt) - xi) // 32
        coh_y = ((cy // cnt) - yi) // 32
        (align_x + coh_x + (sx // 8), align_y + coh_y + (sy // 8))
    } else {
        (0, 0)
    }
    vx2 = clamp(vxi + dvx, -25, 25)
    vy2 = clamp(vyi + dvy, -25, 25)
    step_boids(i + 1, n, px, py, vx, vy, set_at(npx, u, wrap_pos(xi + vx2)), set_at(npy, u, wrap_pos(yi + vy2)), set_at(nvx, u, vx2), set_at(nvy, u, vy2))
}

run_flock : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32))
run_flock = |t, nt, px, py, vx, vy, npx, npy, nvx, nvy| if t >= nt {
    (px, py)
} else {
    (px2, py2, vx2, vy2) = step_boids(0, 32, px, py, vx, vy, npx, npy, nvx, nvy)
    run_flock(t + 1, nt, px2, py2, vx2, vy2, px, py, vx, vy)
}

digest : I32, I32, List(I32), List(I32), I32 -> I32
digest = |i, n, px, py, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    v = get_at(px, u) * 7 + get_at(py, u) * 13
    digest(i + 1, n, px, py, I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    (px, py, vx, vy) = init_boids(0, 32, List.with_capacity(32), List.with_capacity(32), List.with_capacity(32), List.with_capacity(32))
    (npx, npy, nvx, nvy) = init_boids(0, 32, List.with_capacity(32), List.with_capacity(32), List.with_capacity(32), List.with_capacity(32))
    (epx, epy) = run_flock(0, 12, px, py, vx, vy, npx, npy, nvx, nvy)
    digest(0, 32, epx, epy, 37)
}
