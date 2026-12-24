app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_grid : I32, List(I32) -> List(I32)
make_grid = |n, xs|
    if n <= 0 {
        xs
    } else {
        make_grid(n - 1, List.append(xs, 0))
    }

abs_i : I32 -> I32
abs_i = |x| if x < 0 { -x } else { x }

clamp_lo : I32 -> I32
clamp_lo = |v| if v < -200 { -200 } else if v > 200 { 200 } else { v }

update_cell : List(I32), I32, I32, I32 -> List(I32)
update_cell = |grid, x, y, delta|
    if x < 0 or x >= 32 or y < 0 or y >= 32 {
        grid
    } else {
        idx = (y * 32 + x).to_u64_wrap()
        cur = get_i(grid, idx)
        set_i(grid, idx, clamp_lo(cur + delta))
    }

# Bresenham raycast from (x0, y0) to (x1, y1): free (-12) along ray, occupied (+35) at endpoint
trace_ray : List(I32), I32, I32, I32, I32, I32, I32, I32, I32, I32 -> List(I32)
trace_ray = |grid, x, y, x1, y1, dx, dy, sx, sy, err| {
    if x == x1 and y == y1 {
        update_cell(grid, x, y, 35)
    } else {
        g1 = update_cell(grid, x, y, -12)
        e2 = err * 2
        nx = if e2 > -dy { x + sx } else { x }
        e_a = if e2 > -dy { err - dy } else { err }
        ny = if e2 < dx { y + sy } else { y }
        e_b = if e2 < dx { e_a + dx } else { e_a }
        trace_ray(g1, nx, ny, x1, y1, dx, dy, sx, sy, e_b)
    }
}

cast_beam : List(I32), I32, I32, I32, I32 -> List(I32)
cast_beam = |grid, x0, y0, x1, y1| {
    dx = abs_i(x1 - x0)
    dy = abs_i(y1 - y0)
    sx = if x0 < x1 { 1 } else { -1 }
    sy = if y0 < y1 { 1 } else { -1 }
    trace_ray(grid, x0, y0, x1, y1, dx, dy, sx, sy, dx - dy)
}

run_beams : List(I32), I32 -> List(I32)
run_beams = |grid, k|
    if k >= 120 {
        grid
    } else {
        ox = 12 + (k // 24) * 2
        oy = 14 + (k // 30) * 2
        # Synthetic perimeter & obstacle hit points
        side = k % 4
        t = (k * 7 + 5) % 28 + 2
        hx = if side == 0 { t } else if side == 1 { 30 } else if side == 2 { 31 - t } else { 1 }
        hy = if side == 0 { 1 } else if side == 1 { t } else if side == 2 { 30 } else { 31 - t }
        g1 = cast_beam(grid, ox, oy, hx, hy)
        run_beams(g1, k + 1)
    }

hash_grid : List(I32), U64, I32 -> I32
hash_grid = |grid, i, acc|
    if i >= 1024 {
        acc
    } else {
        v = get_i(grid, i)
        hash_grid(grid, i + 1, norm_mod(acc * 31 + v + 250))
    }

main! = || {
    grid = make_grid(1024, [])
    updated = run_beams(grid, 0)
    hash_grid(updated, 0, 19)
}
