const tg = @import("tile_grid.zig");
const ocean = @import("ocean.zig");
const levelset = @import("levelset.zig");
const advect = @import("advect.zig");
const narrowband = @import("narrowband.zig");
const pressure = @import("pressure.zig");

var sim: tg.OceanSim = .{};

export fn benchmark() u64 {
    ocean.initBreakingOcean(&sim);

    const dt: f32 = 0.025;
    const num_steps: usize = 12;
    var max_div_seen: f32 = 0.0;

    var step: usize = 0;
    while (step < num_steps) : (step += 1) {
        // 1. Pure-grid RK2 semi-Lagrangian advection for deep ocean velocities
        advect.advectDeepGridVelocities(&sim, dt);

        // 2. Narrow-band P2G transfer (blending surface particles with deep pure MAC grid)
        narrowband.particleToGridNarrowBand(&sim);

        // 3. Gravity + onshore wind forcing & solid seabed constraints
        pressure.applyExternalForces(&sim, dt, step);

        // 4. Ghost-Fluid Free-Surface Pressure Projection via PCG
        const proj = pressure.projectPressurePCG(&sim, dt);
        if (proj.max_div > max_div_seen) max_div_seen = proj.max_div;

        // 5. Extrapolate divergence-free velocities into air band
        advect.extrapolateVelocities(&sim, 3);

        // 6. Hybrid PIC/FLIP G2P update + RK2 particle advection
        narrowband.gridToParticleFlip(&sim);
        advect.advectParticlesRK2(&sim, dt);

        // 7. Reconstruct combined narrow-band SDF & Eikonal redistance + rebuild active tiles
        levelset.updateAndRedistance(&sim, dt);

        // 8. Ferstl narrow-band maintenance: cull deep interior particles & reseed surface band
        narrowband.maintainNarrowBandParticles(&sim);
    }

    return ocean.digestOcean(&sim, max_div_seen);
}
