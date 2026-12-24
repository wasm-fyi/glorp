app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

isqrt : I64, I64 -> I64
isqrt = |n, x|
    if n <= 0 {
        0
    } else {
        nx = (x + n // x) // 2
        if nx >= x { x } else { isqrt(n, nx) }
    }

# 12 spheres: cx, cy, cz, r (stride 4), fixed-point scale 256
build_spheres : U64, U64, List(I32) -> List(I32)
build_spheres = |i, n, acc|
    if i >= n {
        acc
    } else {
        ii = i.to_i32_wrap()
        cx = ((ii * 173 + 41) % 600) - 300
        cy = ((ii * 131 + 29) % 600) - 300
        cz = 450 + ((ii * 97) % 500)
        r = 70 + (ii % 5) * 18
        b1 = List.append(List.append(acc, cx), cy)
        build_spheres(i + 1, n, List.append(List.append(b1, cz), r))
    }

test_spheres : List(I32), U64, I64, I64, I64, I64, I64, I32 -> I32
test_spheres = |sp, i, dx, dy, dz, a, best_t, best_shade|
    if i >= 12 {
        best_shade
    } else {
        b = i * 4
        cx = get_i32(sp, b).to_i64()
        cy = get_i32(sp, b + 1).to_i64()
        cz = get_i32(sp, b + 2).to_i64()
        r = get_i32(sp, b + 3).to_i64()
        # Ray origin at (0, 0, 0), oc = -center
        half_b = dx * cx + dy * cy + dz * cz
        c = cx * cx + cy * cy + cz * cz - r * r
        disc = half_b * half_b - a * c
        if disc > 0 and half_b > 0 {
            sq = isqrt(disc, half_b + 1)
            t = ((half_b - sq) * 256) // a
            if t > 16 and t < best_t {
                hx = (dx * t) // 256 - cx
                hy = (dy * t) // 256 - cy
                hz = (dz * t) // 256 - cz
                # Light direction (1, 1, -1)
                ndotl = (hx + hy - hz) // (if r > 0 { r } else { 1 })
                shade = if ndotl < 0 { 16 } else { (16 + ndotl * 24).to_i32_wrap() }
                test_spheres(sp, i + 1, dx, dy, dz, a, t, shade)
            } else {
                test_spheres(sp, i + 1, dx, dy, dz, a, best_t, best_shade)
            }
        } else {
            test_spheres(sp, i + 1, dx, dy, dz, a, best_t, best_shade)
        }
    }

trace_row : List(I32), U64, U64, I32 -> I32
trace_row = |sp, py, px, acc|
    if px >= 32 {
        acc
    } else {
        dx = (px.to_i32_wrap() - 16).to_i64() * 16
        dy = (py.to_i32_wrap() - 16).to_i64() * 16
        dz : I64
        dz = 256
        a = dx * dx + dy * dy + dz * dz
        sh = test_spheres(sp, 0, dx, dy, dz, a, 999999, 0)
        trace_row(sp, py, px + 1, mod_p(acc * 29 + sh))
    }

trace_img : List(I32), U64, I32 -> I32
trace_img = |sp, py, acc|
    if py >= 32 {
        acc
    } else {
        trace_img(sp, py + 1, trace_row(sp, py, 0, acc))
    }

main! : () => I32
main! = || trace_img(build_spheres(0, 12, []), 0, 0)
