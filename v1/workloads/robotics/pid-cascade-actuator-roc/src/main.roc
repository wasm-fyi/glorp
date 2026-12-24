app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

clamp_i32 : I32, I32, I32 -> I32
clamp_i32 = |v, lo, hi|
    if v < lo { lo } else if v > hi { hi } else { v }

target_pos : I32, I32 -> I32
target_pos = |traj, step| {
    base = (traj + 1) * 2048
    if step < 40 {
        base
    } else if step < 90 {
        base * 2 + 1024
    } else if step < 140 {
        -base
    } else {
        base // 2
    }
}

# Dual-loop cascade PID: outer position loop -> velocity setpoint, inner velocity loop -> torque
sim_steps : I32, I32, I32, I32, I32, I32, I32, I32, I32 -> I32
sim_steps = |traj, step, pos, vel, pi_pos, prev_ep, pi_vel, prev_ev, acc|
    if step >= 180 {
        acc
    } else {
        sp = target_pos(traj, step)
        ep = sp - pos

        # Outer loop (position PID, scale 256)
        pi_pos_next = clamp_i32(pi_pos + ep // 8, -4096, 4096)
        dp = ep - prev_ep
        vel_cmd_raw = (ep * 180 + pi_pos_next * 24 + dp * 40) // 256
        vel_cmd = clamp_i32(vel_cmd_raw, -1600, 1600)
        # Anti-windup back-calculation on outer loop
        pi_pos_aw = if vel_cmd != vel_cmd_raw { pi_pos } else { pi_pos_next }

        # Inner loop (velocity PID, scale 256)
        ev = vel_cmd - vel
        pi_vel_next = clamp_i32(pi_vel + ev // 4, -3072, 3072)
        dv = ev - prev_ev
        trq_raw = (ev * 220 + pi_vel_next * 48 + dv * 30) // 256
        torque = clamp_i32(trq_raw, -2400, 2400)
        pi_vel_aw = if torque != trq_raw { pi_vel } else { pi_vel_next }

        # Discrete actuator plant with viscous damping and load disturbance
        disturb = ((step * 17 + traj * 31) % 41) - 20
        accel = (torque - (vel * 18) // 256 + disturb) // 4
        vel_next = clamp_i32(vel + accel, -3200, 3200)
        pos_next = pos + vel_next // 4

        next_acc = norm_mod(acc * 31 + pos_next + vel_next * 3 + torque)
        sim_steps(traj, step + 1, pos_next, vel_next, pi_pos_aw, ep, pi_vel_aw, ev, next_acc)
    }

run_trajs : I32, I32 -> I32
run_trajs = |traj, acc|
    if traj >= 12 {
        acc
    } else {
        run_trajs(traj + 1, sim_steps(traj, 0, 0, 0, 0, 0, 0, 0, acc))
    }

main! = || run_trajs(0, 29)
