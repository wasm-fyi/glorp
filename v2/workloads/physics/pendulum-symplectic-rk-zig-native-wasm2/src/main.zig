const NOSC: usize = 32;

var pos_init: [NOSC]i32 = undefined;
var pos: [NOSC]i32 = undefined;
var vel: [NOSC]i32 = undefined;
var acc_f: [NOSC]i32 = undefined;

fn computeAccel() void {
    var i: usize = 0;
    while (i < NOSC) : (i += 1) {
        const left = if (i > 0) pos[i - 1] else 0;
        const right = if (i + 1 < NOSC) pos[i + 1] else 0;
        // Restoring gravity + nearest-neighbor coupling - linear damping
        const restoring = -@divTrunc(pos[i] *% 12, 64);
        const coupling = @divTrunc((left +% right -% pos[i] *% 2) *% 5, 64);
        const damping = -@divTrunc(vel[i] *% 2, 64);
        acc_f[i] = restoring +% coupling +% damping;
    }
}

export fn benchmark() u32 {
    var i: usize = 0;
    while (i < NOSC) : (i += 1) {
        const angle: i32 = @as(i32, @intCast((i *% 97) & 511)) -% 256;
        pos_init[i] = angle *% 16;
        vel[i] = @as(i32, @intCast((i & 7) *% 12)) -% 42;
    }

    @memcpy(&pos, &pos_init);
    computeAccel();

    // Symplectic velocity-Verlet integration steps
    var step: u32 = 0;
    while (step < 256) : (step += 1) {
        i = 0;
        while (i < NOSC) : (i += 1) {
            vel[i] +%= acc_f[i] >> 1;
            pos[i] +%= vel[i] >> 2;
        }
        computeAccel();
        i = 0;
        while (i < NOSC) : (i += 1) {
            vel[i] +%= acc_f[i] >> 1;
        }
    }

    var h: u32 = 2166136261;
    i = 0;
    while (i < NOSC) : (i += 1) {
        h = (h ^ @as(u32, @bitCast(pos[i])) ^ @as(u32, @bitCast(vel[i]))) *% 16777619;
    }
    return h;
}
