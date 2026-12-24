def clamp(v: int, lo: int, hi: int) -> int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v

def benchmark() -> int:
    # Dual-loop position -> velocity PID cascade with anti-windup clamping
    # Fixed-point scale = 256
    setpoints: list[int] = [1024, 2560, 1536, 3072, 512, 2048, 2816, 1280]
    pos: int = 0
    vel: int = 0
    pos_int: int = 0
    vel_int: int = 0
    prev_pos_err: int = 0
    prev_vel_err: int = 0
    # Outer loop gains (Kp, Ki, Kd) and inner loop gains
    kp_p: int = 180
    ki_p: int = 16
    kd_p: int = 40
    kp_v: int = 210
    ki_v: int = 24
    kd_v: int = 32
    digest: int = 0
    step: int = 0
    while step < 256:
        sp: int = setpoints[step >> 5]
        # Outer position PID
        p_err: int = sp - pos
        p_der: int = p_err - prev_pos_err
        prev_pos_err = p_err
        pos_int = clamp(pos_int + p_err, -4096, 4096)
        v_cmd: int = (kp_p * p_err + ki_p * pos_int + kd_p * p_der) >> 8
        v_cmd = clamp(v_cmd, -512, 512)
        # Inner velocity PID
        v_err: int = v_cmd - vel
        v_der: int = v_err - prev_vel_err
        prev_vel_err = v_err
        vel_int = clamp(vel_int + v_err, -2048, 2048)
        torque: int = (kp_v * v_err + ki_v * vel_int + kd_v * v_der) >> 8
        torque = clamp(torque, -384, 384)
        # Second-order damped actuator plant update
        drag: int = vel >> 4
        vel = vel + ((torque - drag) >> 2)
        pos = pos + (vel >> 2)
        digest = (digest * 19 + pos + vel + 8192) % 16777213
        step += 1
    return digest
