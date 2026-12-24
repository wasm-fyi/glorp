const STEPS: usize = 512;

var target_src: [STEPS]i32 = undefined;
var target_pos: [STEPS]i32 = undefined;
var trace_pos: [STEPS]i32 = undefined;

fn clampI32(v: i32, lo: i32, hi: i32) i32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < STEPS) : (i += 1) {
        if (i < 128) {
            target_src[i] = 1000;
        } else if (i < 256) {
            target_src[i] = 2400;
        } else if (i < 384) {
            target_src[i] = 600;
        } else {
            target_src[i] = 1800;
        }
    }

    @memcpy(&target_pos, &target_src);

    var pos: i32 = 0;
    var vel: i32 = 0;
    var pos_int: i32 = 0;
    var pos_prev_err: i32 = 0;
    var vel_int: i32 = 0;
    var vel_prev_err: i32 = 0;

    i = 0;
    while (i < STEPS) : (i += 1) {
        // Outer loop: position PID -> desired velocity
        const p_err = target_pos[i] -% pos;
        pos_int = clampI32(pos_int +% p_err, -8000, 8000);
        const p_der = p_err -% pos_prev_err;
        pos_prev_err = p_err;
        const vel_cmd = clampI32(
            @divTrunc(p_err *% 32 +% pos_int *% 2 +% p_der *% 12, 64),
            -400,
            400,
        );

        // Inner loop: velocity PID -> actuator torque
        const v_err = vel_cmd -% vel;
        vel_int = clampI32(vel_int +% v_err, -4000, 4000);
        const v_der = v_err -% vel_prev_err;
        vel_prev_err = v_err;
        const torque = clampI32(
            @divTrunc(v_err *% 40 +% vel_int *% 4 +% v_der *% 8, 64),
            -250,
            250,
        );

        // Plant dynamics with viscous drag
        vel +%= @divTrunc(torque -% @divTrunc(vel, 8), 4);
        pos +%= vel >> 2;
        trace_pos[i] = pos;
    }

    var acc: u32 = 2166136261;
    i = 0;
    while (i < STEPS) : (i += 1) {
        acc = (acc ^ @as(u32, @bitCast(trace_pos[i]))) *% 16777619;
    }
    return acc;
}
