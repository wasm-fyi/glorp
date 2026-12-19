const std = @import("std");
const mg = @import("mesh_gen.zig");
const fem = @import("fem_assembly.zig");

pub extern "grad_mem" fn grad_mem_reset() void;
pub extern "grad_mem" fn grad_mem_upload_csr(
    row_ptr_src: [*]const u32,
    col_idx_src: [*]const u32,
    val_src: [*]const f64,
    inv_m_src: [*]const f64,
    num_rows: u64,
    nnz: u64,
) void;
pub extern "grad_mem" fn grad_mem_bilaplacian_apply(
    num_rows: u64,
    x_ptr: [*]const @Vector(4, f64),
    out_ptr: [*]@Vector(4, f64),
    tmp_ptr: [*]@Vector(4, f64),
    pin_ptr: [*]const u8,
    pin_weight: f64,
) void;
pub extern "grad_mem" fn grad_mem_store_rgba(
    slot: u64,
    src_ptr: [*]const @Vector(4, f32),
    num_verts: u64,
) i32;

pub const PcgResult = struct {
    solution: []@Vector(4, f64),
    rgba_f32: []@Vector(4, f32),
    iterations: u32,
    residual_l2: f64,
    biharmonic_energy: f64,
    slab_norm_q: i32,
};

pub fn solveBiharmonicGrad(
    alloc: std.mem.Allocator,
    dom: mg.GradDomain,
    sys: fem.FemSystem,
    pin_weight: f64,
    max_iters: u32,
) !PcgResult {
    const n = sys.num_verts;

    grad_mem_upload_csr(
        sys.row_ptr.ptr,
        sys.col_idx.ptr,
        sys.val.ptr,
        sys.inv_mass.ptr,
        @intCast(n),
        @intCast(sys.nnz),
    );

    const x = try alloc.alloc(@Vector(4, f64), n);
    const r = try alloc.alloc(@Vector(4, f64), n);
    const z = try alloc.alloc(@Vector(4, f64), n);
    const p = try alloc.alloc(@Vector(4, f64), n);
    const ap = try alloc.alloc(@Vector(4, f64), n);
    const tmp = try alloc.alloc(@Vector(4, f64), n);

    var rz_old: @Vector(4, f64) = @splat(0.0);
    for (0..n) |i| {
        const pv: @Vector(4, f64) = dom.pin_values[i];
        if (dom.pin_mask[i] != 0) {
            x[i] = pv;
            r[i] = pv * @as(@Vector(4, f64), @splat(pin_weight));
        } else {
            x[i] = @splat(0.0);
            r[i] = @splat(0.0);
        }
    }

    // Initial residual r = b - A*x
    grad_mem_bilaplacian_apply(@intCast(n), x.ptr, ap.ptr, tmp.ptr, dom.pin_mask.ptr, pin_weight);
    for (0..n) |i| {
        r[i] = r[i] - ap[i];
        const inv_d: @Vector(4, f64) = @splat(1.0 / sys.jacobi_diag[i]);
        z[i] = r[i] * inv_d;
        p[i] = z[i];
        rz_old += r[i] * z[i];
    }

    var iters: u32 = 0;
    while (iters < max_iters) : (iters += 1) {
        grad_mem_bilaplacian_apply(@intCast(n), p.ptr, ap.ptr, tmp.ptr, dom.pin_mask.ptr, pin_weight);

        var pap: @Vector(4, f64) = @splat(0.0);
        for (0..n) |i| {
            pap += p[i] * ap[i];
        }

        const safe_pap = @select(f64, pap > @as(@Vector(4, f64), @splat(1e-24)), pap, @as(@Vector(4, f64), @splat(1e-24)));
        const alpha = rz_old / safe_pap;

        var rz_new: @Vector(4, f64) = @splat(0.0);
        var r2: @Vector(4, f64) = @splat(0.0);
        for (0..n) |i| {
            x[i] += alpha * p[i];
            r[i] -= alpha * ap[i];
            const inv_d: @Vector(4, f64) = @splat(1.0 / sys.jacobi_diag[i]);
            z[i] = r[i] * inv_d;
            rz_new += r[i] * z[i];
            r2 += r[i] * r[i];
        }

        const total_r2 = r2[0] + r2[1] + r2[2] + r2[3];
        if (total_r2 < 1e-12) {
            iters += 1;
            break;
        }

        const safe_old = @select(f64, rz_old > @as(@Vector(4, f64), @splat(1e-24)), rz_old, @as(@Vector(4, f64), @splat(1e-24)));
        const beta = rz_new / safe_old;
        for (0..n) |i| {
            p[i] = z[i] + beta * p[i];
        }
        rz_old = rz_new;
    }

    // Compute final residual and discrete biharmonic energy (1/2) * x^T (L M^-1 L) x
    grad_mem_bilaplacian_apply(@intCast(n), x.ptr, ap.ptr, tmp.ptr, dom.pin_mask.ptr, 0.0);
    var res_sum: f64 = 0.0;
    var bi_energy: f64 = 0.0;
    for (0..n) |i| {
        res_sum += r[i][0] * r[i][0] + r[i][1] * r[i][1] + r[i][2] * r[i][2] + r[i][3] * r[i][3];
        bi_energy += x[i][0] * ap[i][0] + x[i][1] * ap[i][1] + x[i][2] * ap[i][2] + x[i][3] * ap[i][3];
    }

    const rgba_f32 = try alloc.alloc(@Vector(4, f32), n);
    for (0..n) |i| {
        rgba_f32[i] = .{
            @floatCast(std.math.clamp(x[i][0], 0.0, 1.0)),
            @floatCast(std.math.clamp(x[i][1], 0.0, 1.0)),
            @floatCast(std.math.clamp(x[i][2], 0.0, 1.0)),
            @floatCast(std.math.clamp(x[i][3], 0.0, 1.0)),
        };
    }

    const slab_q = grad_mem_store_rgba(@intCast(dom.id), rgba_f32.ptr, @intCast(n));

    return .{
        .solution = x,
        .rgba_f32 = rgba_f32,
        .iterations = iters,
        .residual_l2 = @sqrt(res_sum),
        .biharmonic_energy = 0.5 * bi_energy,
        .slab_norm_q = slab_q,
    };
}
