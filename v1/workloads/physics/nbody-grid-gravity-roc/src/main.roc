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

# 32 bodies: x, y, vx, vy, mass (stride 5)
build_bodies : U64, U64, List(I32) -> List(I32)
build_bodies = |i, n, acc|
    if i >= n {
        acc
    } else {
        ii = i.to_i32_wrap()
        x = ((ii * 193 + 47) % 2000) - 1000
        y = ((ii * 257 + 89) % 2000) - 1000
        vx = ((ii * 29 + 11) % 40) - 20
        vy = ((ii * 43 + 17) % 40) - 20
        m = 10 + (ii % 16)
        b1 = List.append(List.append(List.append(acc, x), y), vx)
        build_bodies(i + 1, n, List.append(List.append(b1, vy), m))
    }

accum_accel : List(I32), U64, U64, U64, I64, I64 -> (I32, I32)
accum_accel = |st, i, j, n, ax, ay|
    if j >= n {
        ((ax // 64).to_i32_wrap(), (ay // 64).to_i32_wrap())
    } else if i == j {
        accum_accel(st, i, j + 1, n, ax, ay)
    } else {
        bi = i * 5
        bj = j * 5
        dx = (get_i32(st, bj) - get_i32(st, bi)).to_i64()
        dy = (get_i32(st, bj + 1) - get_i32(st, bi + 1)).to_i64()
        mj = get_i32(st, bj + 4).to_i64()
        r2 = dx * dx + dy * dy + 2500
        fx = (dx * mj * 1024) // r2
        fy = (dy * mj * 1024) // r2
        accum_accel(st, i, j + 1, n, ax + fx, ay + fy)
    }

update_vel : List(I32), U64, U64 -> List(I32)
update_vel = |st, i, n|
    if i >= n {
        st
    } else {
        (ax, ay) = accum_accel(st, i, 0, n, 0, 0)
        b = i * 5
        st1 = set_i32(set_i32(st, b + 2, get_i32(st, b + 2) + ax), b + 3, get_i32(st, b + 3) + ay)
        update_vel(st1, i + 1, n)
    }

update_pos : List(I32), U64, U64, I32 -> (List(I32), I32)
update_pos = |st, i, n, acc|
    if i >= n {
        (st, acc)
    } else {
        b = i * 5
        nx = get_i32(st, b) + get_i32(st, b + 2) // 4
        ny = get_i32(st, b + 1) + get_i32(st, b + 3) // 4
        st1 = set_i32(set_i32(st, b, nx), b + 1, ny)
        update_pos(st1, i + 1, n, mod_p(acc * 29 + nx + ny))
    }

sim_steps : List(I32), U64, I32 -> I32
sim_steps = |st, s, acc|
    if s >= 16 {
        acc
    } else {
        st1 = update_vel(st, 0, 32)
        (st2, nacc) = update_pos(st1, 0, 32, acc)
        sim_steps(st2, s + 1, nacc)
    }

main! : () => I32
main! = || sim_steps(build_bodies(0, 32, []), 0, 0)
