app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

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

build_init : U64, U64, I32, List(I32) -> List(I32)
build_init = |i, n, mult, acc|
    if i >= n {
        acc
    } else {
        v = (((i.to_i32_wrap() * mult + 17) % 1024) - 512) * 4
        build_init(i + 1, n, mult, List.append(acc, v))
    }

accel_at : List(I32), List(I32), U64, U64 -> I32
accel_at = |x, v, i, n| {
    xi = get_i32(x, i)
    vi = get_i32(v, i)
    xl = if i > 0 { get_i32(x, i - 1) } else { 0 }
    xr = if i + 1 < n { get_i32(x, i + 1) } else { 0 }
    # Restoring force + neighbor coupling - damping (fixed-point // 16)
    (0 - xi * 3 + (xl + xr - xi * 2) * 2 - vi) // 16
}

verlet_pos : List(I32), List(I32), List(I32), U64, U64 -> (List(I32), List(I32))
verlet_pos = |x, v, a, i, n|
    if i >= n {
        (x, v)
    } else {
        xi = get_i32(x, i)
        vi = get_i32(v, i)
        ai = get_i32(a, i)
        vhalf = vi + ai // 2
        nx = xi + vhalf // 4
        verlet_pos(set_i32(x, i, nx), set_i32(v, i, vhalf), a, i + 1, n)
    }

verlet_vel : List(I32), List(I32), List(I32), U64, U64 -> (List(I32), List(I32))
verlet_vel = |x, v, a, i, n|
    if i >= n {
        (v, a)
    } else {
        na = accel_at(x, v, i, n)
        nv = get_i32(v, i) + na // 2
        verlet_vel(x, set_i32(v, i, nv), set_i32(a, i, na), i + 1, n)
    }

step_all : List(I32), List(I32), List(I32), U64, I32 -> I32
step_all = |x, v, a, step, acc|
    if step >= 80 {
        acc
    } else {
        (x2, v_half) = verlet_pos(x, v, a, 0, 32)
        (v2, a2) = verlet_vel(x2, v_half, a, 0, 32)
        nacc = mod_p(acc * 29 + get_i32(x2, step % 32) + get_i32(v2, (step * 3) % 32))
        step_all(x2, v2, a2, step + 1, nacc)
    }

main! : () => I32
main! = || {
    x0 = build_init(0, 32, 73, [])
    v0 = build_init(0, 32, 31, [])
    a0 = build_init(0, 32, 11, [])
    step_all(x0, v0, a0, 0, 0)
}
