app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

abs_i32 : I32 -> I32
abs_i32 = |x| if x < 0 { 0 - x } else { x }

# Fixed-point scale 1024; slope segment depends on position x // 4096
slope_sin_cos : I32 -> (I32, I32)
slope_sin_cos = |seg| {
    s = ((seg % 5) + 5) % 5
    if s == 0 {
        (265, 989)
    } else if s == 1 {
        (512, 886)
    } else if s == 2 {
        (0, 1024)
    } else if s == 3 {
        (-350, 962)
    } else {
        (724, 724)
    }
}

step_block : I32, I32, I32, I32, U64, I32 -> I32
step_block = |x, v, mu_s, mu_k, t, acc|
    if t >= 64 {
        mod_p(acc * 37 + x + v)
    } else {
        (sin_t, cos_t) = slope_sin_cos(x // 4096)
        f_grav = (980 * sin_t) // 1024
        normal = (980 * cos_t) // 1024
        f_static_max = (mu_s * normal) // 1024
        f_kinetic = (mu_k * normal) // 1024
        nv = if abs_i32(v) < 8 {
            if abs_i32(f_grav) <= f_static_max {
                0
            } else if f_grav > 0 {
                v + (f_grav - f_kinetic) // 8
            } else {
                v + (f_grav + f_kinetic) // 8
            }
        } else if v > 0 {
            v1 = v + (f_grav - f_kinetic) // 8
            if v1 < 0 and abs_i32(f_grav) <= f_static_max { 0 } else { v1 }
        } else {
            v1 = v + (f_grav + f_kinetic) // 8
            if v1 > 0 and abs_i32(f_grav) <= f_static_max { 0 } else { v1 }
        }
        nx = x + nv // 2
        step_block(nx, nv, mu_s, mu_k, t + 1, mod_p(acc * 17 + nx // 16 + nv))
    }

sim_blocks : U64, I32 -> I32
sim_blocks = |b, acc|
    if b >= 48 {
        acc
    } else {
        bi = b.to_i32_wrap()
        x0 = bi * 512
        v0 = ((bi * 37) % 300) - 100
        mu_s = 320 + (bi % 6) * 60
        mu_k = mu_s - 80
        sim_blocks(b + 1, step_block(x0, v0, mu_s, mu_k, 0, acc))
    }

main! : () => I32
main! = || sim_blocks(0, 0)
