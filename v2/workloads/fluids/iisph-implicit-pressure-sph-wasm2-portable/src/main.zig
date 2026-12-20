const types = @import("types.zig");
const scene = @import("scene.zig");
const iisph = @import("iisph.zig");

var sim: types.SimState = .{};

export fn benchmark() u64 {
    scene.initDoubleSplashScene(&sim);

    var total_iters: usize = 0;
    var max_err: f32 = 0.0;
    var total_time: f32 = 0.0;

    const num_steps: usize = 36;
    var s: usize = 0;
    while (s < num_steps) : (s += 1) {
        const st = iisph.step(&sim, s);
        total_iters += st.jacobi_iters;
        if (st.mean_density_err > max_err) max_err = st.mean_density_err;
        total_time += st.dt;
    }

    return scene.digestState(&sim, total_iters, max_err, total_time);
}
