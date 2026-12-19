const std = @import("std");
const qm = @import("quat_simd.zig");
const ct = @import("cone_twist.zig");
const ragdoll = @import("ragdoll.zig");

var g_arena_buf: [256 * 1024]u8 = undefined;

fn verifySwingTwistInvariants() bool {
    // 1. Verify q == swing * twist reconstruction
    const q_swing_in = qm.Quat.fromAxisAngle(qm.vec3(0, 0.6, 0.8), 0.75);
    const q_twist_in = qm.Quat.fromAxisAngle(qm.vec3(1, 0, 0), 0.42);
    const q = q_swing_in.mul(q_twist_in);
    const st = qm.swingTwistDecomposition(q, qm.vec3(1, 0, 0));
    const recon = st.swing.mul(st.twist);
    const dot_err = @abs(qm.dot4(q.v, recon.v));
    if (@abs(dot_err - 1.0) > 1e-4) return false;

    // 2. Verify elliptical projection lands strictly on boundary (py/ay)^2 + (pz/az)^2 == 1
    const proj = ct.projectOntoEllipse(1.8, -1.2, 1.0, 0.5);
    const ell = (proj.py / 1.0) * (proj.py / 1.0) + (proj.pz / 0.5) * (proj.pz / 0.5);
    if (@abs(ell - 1.0) > 1e-4) return false;

    return true;
}

export fn benchmark() u64 {
    if (!verifySwingTwistInvariants()) return 0xDEAD0001;
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return ragdoll.runRagdollSimulation(fba.allocator()) catch 0xDEAD0002;
}
