const tape_mod = @import("tape.zig");
const WengertTape = tape_mod.WengertTape;
const Vec2 = tape_mod.Vec2;

pub fn evalMlpLoss(
    t: *WengertTape,
    weights: []const Vec2,
    w_nodes: []u32,
    x0: Vec2,
    x1: Vec2,
    target: Vec2,
) u32 {
    t.reset();
    for (weights, 0..) |w, idx| {
        w_nodes[idx] = t.variable(w);
    }

    const vx0 = t.constant(x0);
    const vx1 = t.constant(x1);
    const vtgt = t.constant(target);
    const reg_c = t.constant(Vec2{ 0.005, 0.005 });

    // Hidden layer (4 units): h[j] = tanh(w0*x0 + w1*x1 + b)
    var h: [4]u32 = undefined;
    for (0..4) |j| {
        const w0 = w_nodes[j * 3 + 0];
        const w1 = w_nodes[j * 3 + 1];
        const b = w_nodes[j * 3 + 2];
        const z = t.add(t.add(t.mul(w0, vx0), t.mul(w1, vx1)), b);
        h[j] = t.tanh(z);
    }

    // Output layer: y = sum_j(v[j] * h[j]) + v_bias
    var out = w_nodes[16];
    for (0..4) |j| {
        out = t.add(out, t.mul(w_nodes[12 + j], h[j]));
    }

    // Smooth MSE + L2 regularization over 2 paired samples
    const err = t.sub(out, vtgt);
    var loss = t.mul(t.constant(Vec2{ 0.5, 0.5 }), t.square(err));
    for (0..17) |idx| {
        loss = t.add(loss, t.mul(reg_c, t.square(w_nodes[idx])));
    }
    return t.hadd(loss);
}

// Differentiable symplectic physics trajectory on the Wengert tape
pub fn evalPendulumTrajectory(t: *WengertTape, theta0: Vec2, omega0: Vec2) struct { root: u32, th_node: u32, om_node: u32 } {
    t.reset();
    const th0 = t.variable(theta0);
    const om0 = t.variable(omega0);
    const dt = t.constant(Vec2{ 0.0625, 0.0625 });
    const half_dt = t.constant(Vec2{ 0.03125, 0.03125 });
    const g_over_l = t.constant(Vec2{ 9.81, 9.81 });
    const damping = t.constant(Vec2{ 0.985, 0.985 });
    const half = t.constant(Vec2{ 0.5, 0.5 });
    const one = t.constant(Vec2{ 1.0, 1.0 });

    var th = th0;
    var om = om0;
    for (0..16) |_| {
        // Velocity-Verlet / Stormer-Verlet step
        const acc1 = t.mul(t.constant(Vec2{ -1.0, -1.0 }), t.mul(g_over_l, t.sin(th)));
        const om_half = t.add(om, t.mul(half_dt, acc1));
        th = t.add(th, t.mul(dt, om_half));
        const acc2 = t.mul(t.constant(Vec2{ -1.0, -1.0 }), t.mul(g_over_l, t.sin(th)));
        om = t.mul(damping, t.add(om_half, t.mul(half_dt, acc2)));
    }

    // Objective: final Hamiltonian energy + target angle deviation
    const kinetic = t.mul(half, t.square(om));
    const potential = t.mul(g_over_l, t.sub(one, t.cos(th)));
    const energy = t.add(kinetic, potential);
    const target_cost = t.square(t.sub(th, t.constant(Vec2{ 0.35, -0.25 })));
    const obj = t.sqrt(t.add(t.add(energy, target_cost), t.constant(Vec2{ 1e-4, 1e-4 })));
    return .{ .root = obj, .th_node = th0, .om_node = om0 };
}
