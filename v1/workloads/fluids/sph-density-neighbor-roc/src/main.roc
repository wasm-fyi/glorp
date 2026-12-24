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

init_particles : I32, I32, List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
init_particles = |i, n, px, py, vx, vy| if i >= n {
    (px, py, vx, vy)
} else {
    gx = (i % 6) * 45 + 30 + (i % 3) * 5
    gy = (i // 6) * 45 + 30 + (i % 4) * 4
    init_particles(i + 1, n, List.append(px, gx), List.append(py, gy), List.append(vx, (i % 5) - 2), List.append(vy, (i % 3) - 1))
}

init_zeros : I32, I32, List(I32) -> List(I32)
init_zeros = |i, n, acc| if i >= n { acc } else { init_zeros(i + 1, n, List.append(acc, 0)) }

calc_density_j : I32, I32, I32, I32, List(I32), List(I32), I32 -> I32
calc_density_j = |j, n, xi, yi, px, py, acc| if j >= n {
    acc
} else {
    dx = xi - get_at(px, to_u64(j))
    dy = yi - get_at(py, to_u64(j))
    r2 = dx * dx + dy * dy
    h2 = 6400
    w = if r2 < h2 {
        d = (h2 - r2) // 32
        (d * d) // 16
    } else {
        0
    }
    calc_density_j(j + 1, n, xi, yi, px, py, acc + w)
}

compute_densities : I32, I32, List(I32), List(I32), List(I32) -> List(I32)
compute_densities = |i, n, px, py, rho| if i >= n {
    rho
} else {
    d = calc_density_j(0, n, get_at(px, to_u64(i)), get_at(py, to_u64(i)), px, py, 0)
    compute_densities(i + 1, n, px, py, set_at(rho, to_u64(i), d))
}

force_j : I32, I32, I32, I32, I32, I32, List(I32), List(I32), List(I32), I32, I32 -> (I32, I32)
force_j = |j, n, i, xi, yi, pi, px, py, rho, fx, fy| if j >= n {
    (fx, fy)
} else if i == j {
    force_j(j + 1, n, i, xi, yi, pi, px, py, rho, fx, fy)
} else {
    dx = xi - get_at(px, to_u64(j))
    dy = yi - get_at(py, to_u64(j))
    r2 = dx * dx + dy * dy
    if r2 > 0 and r2 < 6400 {
        pj = get_at(rho, to_u64(j)) - 4000
        scale = ((pi + pj) * (6400 - r2)) // 1000000
        force_j(j + 1, n, i, xi, yi, pi, px, py, rho, fx + (dx * scale) // 32, fy + (dy * scale) // 32)
    } else {
        force_j(j + 1, n, i, xi, yi, pi, px, py, rho, fx, fy)
    }
}

integrate : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32), List(I32))
integrate = |i, n, px, py, vx, vy, rho| if i >= n {
    (px, py, vx, vy)
} else {
    u = to_u64(i)
    xi = get_at(px, u)
    yi = get_at(py, u)
    pi = get_at(rho, u) - 4000
    (fx, fy) = force_j(0, n, i, xi, yi, pi, px, py, rho, 0, 2)
    nvx = get_at(vx, u) + fx
    nvy = get_at(vy, u) + fy
    nx = xi + nvx
    ny = yi + nvy
    (cx, cvx) = if nx < 0 { (0, -nvx // 2) } else if nx > 320 { (320, -nvx // 2) } else { (nx, nvx) }
    (cy, cvy) = if ny < 0 { (0, -nvy // 2) } else if ny > 320 { (320, -nvy // 2) } else { (ny, nvy) }
    integrate(i + 1, n, set_at(px, u, cx), set_at(py, u, cy), set_at(vx, u, cvx), set_at(vy, u, cvy), rho)
}

run_sph : I32, I32, List(I32), List(I32), List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
run_sph = |t, nt, px, py, vx, vy, rho| if t >= nt {
    (px, py, rho)
} else {
    rho2 = compute_densities(0, 36, px, py, rho)
    (px2, py2, vx2, vy2) = integrate(0, 36, px, py, vx, vy, rho2)
    run_sph(t + 1, nt, px2, py2, vx2, vy2, rho2)
}

digest : I32, I32, List(I32), List(I32), List(I32), I32 -> I32
digest = |i, n, px, py, rho, acc| if i >= n {
    acc
} else {
    u = to_u64(i)
    v = get_at(px, u) * 7 + get_at(py, u) * 11 + (get_at(rho, u) % 10000)
    digest(i + 1, n, px, py, rho, I64.to_i32_wrap((I32.to_i64(acc) * 19 + I32.to_i64(v)) % I32.to_i64(mod_val)))
}

main! = || {
    (px, py, vx, vy) = init_particles(0, 36, List.with_capacity(36), List.with_capacity(36), List.with_capacity(36), List.with_capacity(36))
    rho = init_zeros(0, 36, List.with_capacity(36))
    (px2, py2, rho2) = run_sph(0, 8, px, py, vx, vy, rho)
    digest(0, 36, px2, py2, rho2, 17)
}
