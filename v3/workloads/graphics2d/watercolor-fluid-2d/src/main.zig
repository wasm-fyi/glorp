const std = @import("std");
const paper_mod = @import("paper.zig");
const fluid_mod = @import("fluid.zig");
const pigment_mod = @import("pigment.zig");
const km_mod = @import("kubelka_munk.zig");

const W = paper_mod.W;
const H = paper_mod.H;
const CELLS = paper_mod.CELLS;
const U_STRIDE = W + 1;

const PaperGrid = paper_mod.PaperGrid;
const FluidGrid = fluid_mod.FluidGrid;
const PigmentState = pigment_mod.PigmentState;
const GlazeCanvas = km_mod.GlazeCanvas;

// 1 MiB static memory64 arena reset via FixedBufferAllocator on every benchmark() call
var arena_mem: [1024 * 1024]u8 align(16) = undefined;

fn stampBrushStroke(
    paper: *PaperGrid,
    fluid: *FluidGrid,
    pigment: *PigmentState,
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
    angle: f32,
    water_amount: f32,
    weights: [pigment_mod.NUM_PIGMENTS]f32,
) void {
    const cos_a = @cos(angle);
    const sin_a = @sin(angle);
    const inv_rx2 = 1.0 / @max(rx * rx, 1.0);
    const inv_ry2 = 1.0 / @max(ry * ry, 1.0);

    for (0..H) |y| {
        const dy = @as(f32, @floatFromInt(y)) - cy;
        for (0..W) |x| {
            const dx = @as(f32, @floatFromInt(x)) - cx;
            const lx = dx * cos_a + dy * sin_a;
            const ly = -dx * sin_a + dy * cos_a;
            const r2 = lx * lx * inv_rx2 + ly * ly * inv_ry2;
            if (r2 >= 1.0) continue;

            const falloff = 1.0 - r2;
            const soft = falloff * falloff * (3.0 - 2.0 * falloff);
            const idx = y * W + x;

            // Paper height modulates initial brush pickup slightly
            const pickup = 0.85 + 0.15 * (1.0 - paper.height[idx]);
            const wet_val = std.math.clamp(0.35 + 0.65 * soft, 0.0, 1.0);
            if (wet_val > paper.wet_mask[idx]) {
                paper.wet_mask[idx] = wet_val;
            }
            paper.pore_sat[idx] = std.math.clamp(paper.pore_sat[idx] + soft * 0.25, 0.0, paper.capacity[idx]);
            fluid.p[idx] = std.math.clamp(fluid.p[idx] + water_amount * soft * pickup, 0.0, 3.2);

            // Impart subtle stroke direction velocity along brush tangent
            if (x > 0 and x < W) {
                fluid.u[y * U_STRIDE + x] = std.math.clamp(fluid.u[y * U_STRIDE + x] + cos_a * 0.22 * soft, -2.5, 2.5);
            }
            if (y > 0 and y < H) {
                fluid.v[y * W + x] = std.math.clamp(fluid.v[y * W + x] + sin_a * 0.22 * soft, -2.5, 2.5);
            }

            for (0..pigment_mod.NUM_PIGMENTS) |k| {
                if (weights[k] > 0.0) {
                    pigment.suspended[k][idx] = std.math.clamp(
                        pigment.suspended[k][idx] + weights[k] * soft * pickup,
                        0.0,
                        4.5,
                    );
                }
            }
        }
    }
}

fn dropClearWaterBloom(
    paper: *PaperGrid,
    fluid: *FluidGrid,
    cx: f32,
    cy: f32,
    radius: f32,
    water_amount: f32,
) void {
    const inv_r2 = 1.0 / @max(radius * radius, 1.0);
    for (0..H) |y| {
        const dy = @as(f32, @floatFromInt(y)) - cy;
        for (0..W) |x| {
            const dx = @as(f32, @floatFromInt(x)) - cx;
            const d2 = dx * dx + dy * dy;
            const r2 = d2 * inv_r2;
            if (r2 >= 1.0) continue;

            const falloff = 1.0 - r2;
            const idx = y * W + x;
            paper.wet_mask[idx] = @max(paper.wet_mask[idx], std.math.clamp(0.4 + 0.6 * falloff, 0.0, 1.0));
            fluid.p[idx] = std.math.clamp(fluid.p[idx] + water_amount * falloff * falloff, 0.0, 3.5);

            // Radial outward surge triggers backrun edge ring
            const dist = @sqrt(@max(d2, 1e-4));
            const impulse = 0.45 * falloff;
            if (x > 0 and x < W) {
                fluid.u[y * U_STRIDE + x] = std.math.clamp(fluid.u[y * U_STRIDE + x] + (dx / dist) * impulse, -2.5, 2.5);
            }
            if (y > 0 and y < H) {
                fluid.v[y * W + x] = std.math.clamp(fluid.v[y * W + x] + (dy / dist) * impulse, -2.5, 2.5);
            }
        }
    }
}

fn stepSimulation(
    paper: *PaperGrid,
    fluid: *FluidGrid,
    pigment: *PigmentState,
    steps: usize,
    dt: f32,
    evap_rate: f32,
) void {
    const viscosity: f32 = 0.14;
    const slope_strength: f32 = 0.42;
    const edge_strength: f32 = 0.68;

    for (0..steps) |_| {
        paper.updateEdgeDarkeningMask();
        fluid.updateVelocities(paper, dt, viscosity, slope_strength, edge_strength);
        fluid.relaxDivergence(paper, 14, evap_rate, dt);
        fluid.advectFluid(paper, dt);
        fluid.capillaryFlow(paper, 0.34, 0.44, dt);

        pigment.advectPigment(fluid, paper, dt);
        pigment.transferPigment(fluid, paper, dt);
        pigment.simulateCapillary(paper, dt);
    }
}

fn hashDepositedState(
    blake: *std.crypto.hash.Blake3,
    xx: *std.hash.XxHash64,
    pigment: *const PigmentState,
) void {
    var chunk: [256]u8 = undefined;
    for (0..pigment_mod.NUM_PIGMENTS) |k| {
        const dep = pigment.deposited[k];
        var idx: usize = 0;
        while (idx < dep.len) {
            const take: usize = @min(128, dep.len - idx);
            for (0..take) |j| {
                const qf = std.math.clamp(dep[idx + j] * 1024.0 + 0.5, 0.0, 65535.0);
                const qi: u16 = @intFromFloat(qf);
                std.mem.writeInt(u16, chunk[j * 2 ..][0..2], qi, .little);
            }
            blake.update(chunk[0 .. take * 2]);
            xx.update(chunk[0 .. take * 2]);
            idx += take;
        }
    }
}

fn runWatercolorPipeline() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_mem);
    const alloc = fba.allocator();

    var paper = try PaperGrid.init(alloc);
    var fluid = try FluidGrid.init(alloc);
    var pigment = try PigmentState.init(alloc);
    var canvas = try GlazeCanvas.init(alloc);

    paper.generate(0x5741_5445_5243_4F4C);
    canvas.initPaperSubstrate(paper.height);

    var blake = std.crypto.hash.Blake3.init(.{});
    var xx = std.hash.XxHash64.init(0x4355_5254_4953_3937);

    // Glaze 1: Wet-on-wet atmospheric wash (Ultramarine + Yellow Ochre + Rose bleed)
    stampBrushStroke(&paper, &fluid, &pigment, 26.0, 24.0, 22.0, 15.0, 0.42, 1.35, .{ 0.85, 0.0, 0.05, 0.45 });
    stampBrushStroke(&paper, &fluid, &pigment, 39.0, 34.0, 17.0, 13.0, -0.35, 1.15, .{ 0.10, 0.0, 0.72, 0.18 });
    stepSimulation(&paper, &fluid, &pigment, 32, 0.16, 0.012);
    pigment.dryGlaze(&paper);
    canvas.compositeGlaze(&pigment.deposited);
    hashDepositedState(&blake, &xx, &pigment);

    // Glaze 2: Wet-on-dry layered wash + clear-water backrun bloom
    paper.clearTransientWet();
    fluid.reset();
    pigment.resetForNextGlaze();
    stampBrushStroke(&paper, &fluid, &pigment, 32.0, 33.0, 19.0, 12.0, -0.60, 1.25, .{ 0.35, 0.78, 0.0, 0.12 });
    stepSimulation(&paper, &fluid, &pigment, 16, 0.16, 0.014);
    dropClearWaterBloom(&paper, &fluid, 31.0, 32.0, 9.5, 1.40);
    stepSimulation(&paper, &fluid, &pigment, 20, 0.16, 0.016);
    pigment.dryGlaze(&paper);
    canvas.compositeGlaze(&pigment.deposited);
    hashDepositedState(&blake, &xx, &pigment);

    // Glaze 3: Wet-on-dry detail shadow glaze (Quinacridone Rose + Burnt Sienna)
    paper.clearTransientWet();
    fluid.reset();
    pigment.resetForNextGlaze();
    stampBrushStroke(&paper, &fluid, &pigment, 24.0, 38.0, 14.0, 9.0, 0.78, 1.05, .{ 0.12, 0.52, 0.68, 0.0 });
    stepSimulation(&paper, &fluid, &pigment, 22, 0.16, 0.015);
    pigment.dryGlaze(&paper);
    canvas.compositeGlaze(&pigment.deposited);
    hashDepositedState(&blake, &xx, &pigment);

    // Finalize RGB canvas and verify non-trivial optical output
    canvas.finalizeRgb();
    var min_rgb: u8 = 255;
    var max_rgb: u8 = 0;
    for (canvas.rgb_out) |b| {
        if (b < min_rgb) min_rgb = b;
        if (b > max_rgb) max_rgb = b;
    }
    if (max_rgb <= min_rgb) @trap();

    blake.update(canvas.rgb_out);
    xx.update(canvas.rgb_out);

    var digest: [32]u8 = undefined;
    blake.final(&digest);
    const b0 = std.mem.readInt(u64, digest[0..8], .little);
    const b1 = std.mem.readInt(u64, digest[8..16], .little);
    const x0 = xx.final();

    return b0 ^ (b1 *% 0x9E37_79B9_7F4A_7C15) ^ x0;
}

pub export fn benchmark() u64 {
    return runWatercolorPipeline() catch @trap();
}

test "watercolor pipeline determinism" {
    const a = benchmark();
    const b = benchmark();
    try std.testing.expectEqual(a, b);
}
