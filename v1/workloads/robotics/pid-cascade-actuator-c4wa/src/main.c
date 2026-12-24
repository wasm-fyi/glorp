int clamp_i(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

extern int benchmark() {
    int *target = (int *)1024;
    int *pos_log = (int *)5120;
    int steps = 512;
    int i;
    int trial;
    int acc = -2128831035;

    for (i = 0; i < steps; i++) {
        if (i < 128) target[i] = 10000;
        else if (i < 256) target[i] = -6000;
        else if (i < 384) target[i] = 14000;
        else target[i] = 2000;
    }

    for (trial = 0; trial < 12; trial++) {
        int pos = 0;
        int vel = 0;
        int p_int = 0;
        int p_prev_err = 0;
        int v_int = 0;
        int v_prev_err = 0;
        int kp_p = 180 + trial * 6;
        int ki_p = 12;
        int kd_p = 35;
        int kp_v = 220 + trial * 4;
        int ki_v = 18;
        int kd_v = 20;

        for (i = 0; i < steps; i++) {
            int p_err = target[i] - pos;
            int p_der = p_err - p_prev_err;
            int v_cmd;
            int v_err;
            int v_der;
            int torque;
            int drag;

            p_int = clamp_i(p_int + p_err, -40000, 40000);
            v_cmd = (kp_p * p_err + ki_p * p_int + kd_p * p_der) >> 8;
            v_cmd = clamp_i(v_cmd, -3000, 3000);
            p_prev_err = p_err;

            v_err = v_cmd - vel;
            v_der = v_err - v_prev_err;
            v_int = clamp_i(v_int + v_err, -30000, 30000);
            torque = (kp_v * v_err + ki_v * v_int + kd_v * v_der) >> 8;
            torque = clamp_i(torque, -2000, 2000);
            v_prev_err = v_err;

            drag = vel >> 5;
            vel = vel + ((torque - drag) >> 3);
            pos = pos + (vel >> 2);
            pos_log[i] = pos;
        }

        for (i = 0; i < steps; i += 4) {
            acc = (acc ^ pos_log[i]) * 16777619;
        }
    }
    return (int)acc;
}
