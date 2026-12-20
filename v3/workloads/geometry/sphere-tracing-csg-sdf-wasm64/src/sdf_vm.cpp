#include "sdf_vm.hpp"
#include "glorp_shim.h"

#include <math.h>

namespace {

inline v128_t splat(float v) { return wasm_f32x4_splat(v); }

inline v128_t length2(v128_t x, v128_t y) {
    return wasm_f32x4_sqrt(wasm_f32x4_add(wasm_f32x4_mul(x, x), wasm_f32x4_mul(y, y)));
}

inline v128_t length3(v128_t x, v128_t y, v128_t z) {
    v128_t xx = wasm_f32x4_mul(x, x);
    v128_t yy = wasm_f32x4_mul(y, y);
    v128_t zz = wasm_f32x4_mul(z, z);
    return wasm_f32x4_sqrt(wasm_f32x4_add(wasm_f32x4_add(xx, yy), zz));
}

inline v128_t clamp01(v128_t v) {
    return wasm_f32x4_min(wasm_f32x4_max(v, splat(0.0f)), splat(1.0f));
}

inline v128_t mix4(v128_t a, v128_t b, v128_t t) {
    return wasm_f32x4_add(a, wasm_f32x4_mul(wasm_f32x4_sub(b, a), t));
}

inline v128_t smin4(v128_t a, v128_t b, float k) {
    v128_t vk = splat(k);
    v128_t inv_k = splat(1.0f / k);
    v128_t h = clamp01(wasm_f32x4_add(splat(0.5f), wasm_f32x4_mul(splat(0.5f), wasm_f32x4_mul(wasm_f32x4_sub(b, a), inv_k))));
    v128_t m = mix4(b, a, h);
    v128_t corr = wasm_f32x4_mul(wasm_f32x4_mul(vk, h), wasm_f32x4_sub(splat(1.0f), h));
    return wasm_f32x4_sub(m, corr);
}

inline v128_t smax4(v128_t a, v128_t b, float k) {
    return wasm_f32x4_neg(smin4(wasm_f32x4_neg(a), wasm_f32x4_neg(b), k));
}

} // namespace

void SdfProgram::push(SdfOp op, float p0, float p1, float p2, float p3) {
    if (len >= cap) {
        size_t new_cap = cap ? cap * 2 : 64;
        SdfInstr* next = static_cast<SdfInstr*>(glorp_malloc(new_cap * sizeof(SdfInstr)));
        if (code && len) {
            for (size_t i = 0; i < len; ++i) next[i] = code[i];
        }
        code = next;
        cap = new_cap;
    }
    SdfInstr ins{};
    ins.op = op;
    ins.p[0] = p0;
    ins.p[1] = p1;
    ins.p[2] = p2;
    ins.p[3] = p3;
    code[len++] = ins;
}

SdfProgram build_csg_scene() {
    SdfProgram prog{nullptr, 0, 0};

    // 1. Hollowed rounded box core: (Box - 3 orthogonal cylinders)
    prog.push(OP_PUSH_ROT_Y, 0.389418f, 0.921061f); // sin(0.4), cos(0.4)
    prog.push(OP_ROUND_BOX, 0.95f, 0.95f, 0.95f, 0.12f);
    prog.push(OP_SPHERE, 0.0f, 0.0f, 0.0f, 1.24f);
    prog.push(OP_INTERSECT);

    // Subtract vertical cylinder
    prog.push(OP_CYLINDER_Y, 0.56f, 1.35f);
    prog.push(OP_SMOOTH_SUBTRACT, 0.06f);

    // Subtract X-aligned cylinder via 90-deg Z/X rot (rotate Y then cylinder)
    prog.push(OP_PUSH_ROT_X, 1.0f, 0.0f);
    prog.push(OP_CYLINDER_Y, 0.52f, 1.35f);
    prog.push(OP_POP_XFORM);
    prog.push(OP_SMOOTH_SUBTRACT, 0.06f);

    // Subtract rotated octahedron cavity
    prog.push(OP_PUSH_TRANS, 0.0f, 0.15f, 0.0f);
    prog.push(OP_OCTAHEDRON, 1.15f);
    prog.push(OP_POP_XFORM);
    prog.push(OP_SMOOTH_SUBTRACT, 0.05f);

    // Onion shell inner sphere
    prog.push(OP_SPHERE, 0.0f, 0.0f, 0.0f, 0.52f);
    prog.push(OP_ONION, 0.08f);
    prog.push(OP_UNION);
    prog.push(OP_POP_XFORM);

    // 2. Orbiting tilted torus ring smooth-unioned with capsule struts
    prog.push(OP_PUSH_TRANS, 0.0f, 0.10f, 0.0f);
    prog.push(OP_PUSH_ROT_X, 0.479426f, 0.877583f); // 0.5 rad
    prog.push(OP_TORUS, 1.48f, 0.14f);
    prog.push(OP_CAPSULE, -1.35f, 0.0f, 0.0f, 0.11f);
    prog.push(OP_SMOOTH_UNION, 0.18f);
    prog.push(OP_CAPSULE, 0.0f, -1.35f, 0.0f, 0.11f);
    prog.push(OP_SMOOTH_UNION, 0.18f);
    prog.push(OP_POP_XFORM);
    prog.push(OP_POP_XFORM);
    prog.push(OP_SMOOTH_UNION, 0.12f);

    // 3. Satellite spheres
    prog.push(OP_SPHERE, -1.85f, 0.35f, -0.40f, 0.42f);
    prog.push(OP_SMOOTH_UNION, 0.16f);
    prog.push(OP_SPHERE, 1.75f, -0.15f, 0.65f, 0.38f);
    prog.push(OP_SMOOTH_UNION, 0.16f);

    // 4. Ground plane at y = -1.25
    prog.push(OP_PLANE_Y, -1.25f);
    prog.push(OP_UNION);

    return prog;
}

v128_t eval_rpn_sdf4(const SdfProgram& prog, const Vec3x4& world_p) {
    v128_t val_stack[16];
    Vec3x4 xform_stack[8];
    int vsp = 0;
    int xsp = 0;
    xform_stack[0] = world_p;

    const v128_t zero = splat(0.0f);

    for (size_t i = 0; i < prog.len; ++i) {
        const SdfInstr& ins = prog.code[i];
        const Vec3x4& p = xform_stack[xsp];

        switch (ins.op) {
        case OP_PUSH_TRANS: {
            Vec3x4 np{
                wasm_f32x4_sub(p.x, splat(ins.p[0])),
                wasm_f32x4_sub(p.y, splat(ins.p[1])),
                wasm_f32x4_sub(p.z, splat(ins.p[2])),
            };
            xform_stack[++xsp] = np;
            break;
        }
        case OP_PUSH_ROT_Y: {
            v128_t s = splat(ins.p[0]);
            v128_t c = splat(ins.p[1]);
            Vec3x4 np{
                wasm_f32x4_add(wasm_f32x4_mul(c, p.x), wasm_f32x4_mul(s, p.z)),
                p.y,
                wasm_f32x4_sub(wasm_f32x4_mul(c, p.z), wasm_f32x4_mul(s, p.x)),
            };
            xform_stack[++xsp] = np;
            break;
        }
        case OP_PUSH_ROT_X: {
            v128_t s = splat(ins.p[0]);
            v128_t c = splat(ins.p[1]);
            Vec3x4 np{
                p.x,
                wasm_f32x4_sub(wasm_f32x4_mul(c, p.y), wasm_f32x4_mul(s, p.z)),
                wasm_f32x4_add(wasm_f32x4_mul(s, p.y), wasm_f32x4_mul(c, p.z)),
            };
            xform_stack[++xsp] = np;
            break;
        }
        case OP_POP_XFORM:
            if (xsp > 0) --xsp;
            break;

        case OP_SPHERE: {
            v128_t dx = wasm_f32x4_sub(p.x, splat(ins.p[0]));
            v128_t dy = wasm_f32x4_sub(p.y, splat(ins.p[1]));
            v128_t dz = wasm_f32x4_sub(p.z, splat(ins.p[2]));
            val_stack[vsp++] = wasm_f32x4_sub(length3(dx, dy, dz), splat(ins.p[3]));
            break;
        }
        case OP_ROUND_BOX: {
            v128_t qx = wasm_f32x4_sub(wasm_f32x4_abs(p.x), splat(ins.p[0]));
            v128_t qy = wasm_f32x4_sub(wasm_f32x4_abs(p.y), splat(ins.p[1]));
            v128_t qz = wasm_f32x4_sub(wasm_f32x4_abs(p.z), splat(ins.p[2]));
            v128_t out_d = length3(wasm_f32x4_max(qx, zero), wasm_f32x4_max(qy, zero), wasm_f32x4_max(qz, zero));
            v128_t in_d = wasm_f32x4_min(wasm_f32x4_max(qx, wasm_f32x4_max(qy, qz)), zero);
            val_stack[vsp++] = wasm_f32x4_sub(wasm_f32x4_add(out_d, in_d), splat(ins.p[3]));
            break;
        }
        case OP_TORUS: {
            v128_t qx = wasm_f32x4_sub(length2(p.x, p.z), splat(ins.p[0]));
            val_stack[vsp++] = wasm_f32x4_sub(length2(qx, p.y), splat(ins.p[1]));
            break;
        }
        case OP_CYLINDER_Y: {
            v128_t dx = wasm_f32x4_sub(length2(p.x, p.z), splat(ins.p[0]));
            v128_t dy = wasm_f32x4_sub(wasm_f32x4_abs(p.y), splat(ins.p[1]));
            v128_t out_d = length2(wasm_f32x4_max(dx, zero), wasm_f32x4_max(dy, zero));
            v128_t in_d = wasm_f32x4_min(wasm_f32x4_max(dx, dy), zero);
            val_stack[vsp++] = wasm_f32x4_add(out_d, in_d);
            break;
        }
        case OP_CAPSULE: {
            // Symmetric segment between (-ax,-ay,-az) and (ax,ay,az)
            v128_t ax = splat(ins.p[0]);
            v128_t ay = splat(ins.p[1]);
            v128_t az = splat(ins.p[2]);
            v128_t pax = wasm_f32x4_add(p.x, ax);
            v128_t pay = wasm_f32x4_add(p.y, ay);
            v128_t paz = wasm_f32x4_add(p.z, az);
            v128_t bax = wasm_f32x4_mul(ax, splat(2.0f));
            v128_t bay = wasm_f32x4_mul(ay, splat(2.0f));
            v128_t baz = wasm_f32x4_mul(az, splat(2.0f));
            v128_t num = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(pax, bax), wasm_f32x4_mul(pay, bay)), wasm_f32x4_mul(paz, baz));
            v128_t den = wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(bax, bax), wasm_f32x4_mul(bay, bay)), wasm_f32x4_mul(baz, baz));
            v128_t h = clamp01(wasm_f32x4_div(num, den));
            v128_t rx = wasm_f32x4_sub(pax, wasm_f32x4_mul(bax, h));
            v128_t ry = wasm_f32x4_sub(pay, wasm_f32x4_mul(bay, h));
            v128_t rz = wasm_f32x4_sub(paz, wasm_f32x4_mul(baz, h));
            val_stack[vsp++] = wasm_f32x4_sub(length3(rx, ry, rz), splat(ins.p[3]));
            break;
        }
        case OP_PLANE_Y:
            val_stack[vsp++] = wasm_f32x4_sub(p.y, splat(ins.p[0]));
            break;

        case OP_OCTAHEDRON: {
            v128_t ax = wasm_f32x4_abs(p.x);
            v128_t ay = wasm_f32x4_abs(p.y);
            v128_t az = wasm_f32x4_abs(p.z);
            v128_t sum = wasm_f32x4_sub(wasm_f32x4_add(wasm_f32x4_add(ax, ay), az), splat(ins.p[0]));
            val_stack[vsp++] = wasm_f32x4_mul(sum, splat(0.57735027f));
            break;
        }
        case OP_ONION:
            val_stack[vsp - 1] = wasm_f32x4_sub(wasm_f32x4_abs(val_stack[vsp - 1]), splat(ins.p[0]));
            break;

        case OP_UNION:
            val_stack[vsp - 2] = wasm_f32x4_min(val_stack[vsp - 2], val_stack[vsp - 1]);
            --vsp;
            break;

        case OP_INTERSECT:
            val_stack[vsp - 2] = wasm_f32x4_max(val_stack[vsp - 2], val_stack[vsp - 1]);
            --vsp;
            break;

        case OP_SUBTRACT:
            val_stack[vsp - 2] = wasm_f32x4_max(val_stack[vsp - 2], wasm_f32x4_neg(val_stack[vsp - 1]));
            --vsp;
            break;

        case OP_SMOOTH_UNION:
            val_stack[vsp - 2] = smin4(val_stack[vsp - 2], val_stack[vsp - 1], ins.p[0]);
            --vsp;
            break;

        case OP_SMOOTH_SUBTRACT:
            val_stack[vsp - 2] = smax4(val_stack[vsp - 2], wasm_f32x4_neg(val_stack[vsp - 1]), ins.p[0]);
            --vsp;
            break;
        }
    }
    return val_stack[0];
}

/// Keinert et al. (2014) Enhanced Sphere Tracing with over-relaxation omega = 1.55
/// over a 4-ray SIMD128 packet.
TracePacketResult trace_packet_enhanced(const SdfProgram& prog, const RayPacket4& ray, float t_max, float pixel_radius) {
    const v128_t vt_max = splat(t_max);
    const v128_t vpix = splat(pixel_radius);
    const v128_t vomega = splat(1.55f);
    const v128_t vzero = splat(0.0f);

    v128_t t = splat(0.05f);
    v128_t prev_radius = splat(0.0f);
    v128_t step_len = splat(0.0f);
    v128_t hit_mask = wasm_i32x4_splat(0);
    v128_t active_mask = wasm_i32x4_splat(-1);

    v128_t cand_err = splat(1e20f);
    v128_t cand_t = t;
    v128_t final_d = splat(1e20f);

    uint32_t steps = 0;
    constexpr int MAX_STEPS = 72;

    for (int iter = 0; iter < MAX_STEPS; ++iter) {
        if (!wasm_v128_any_true(active_mask)) break;
        ++steps;

        Vec3x4 p{
            wasm_f32x4_add(ray.orig.x, wasm_f32x4_mul(ray.dir.x, t)),
            wasm_f32x4_add(ray.orig.y, wasm_f32x4_mul(ray.dir.y, t)),
            wasm_f32x4_add(ray.orig.z, wasm_f32x4_mul(ray.dir.z, t)),
        };

        v128_t signed_r = eval_rpn_sdf4(prog, p);
        v128_t abs_r = wasm_f32x4_abs(signed_r);

        // Over-relaxation Lipschitz check: if step_len > prev_radius + abs_r, over-stepped!
        v128_t overstep = wasm_f32x4_gt(step_len, wasm_f32x4_add(prev_radius, abs_r));
        // Revert t by (step_len - prev_radius) on over-stepped lanes
        v128_t revert = wasm_f32x4_sub(step_len, prev_radius);
        t = wasm_v128_bitselect(wasm_f32x4_sub(t, revert), t, wasm_v128_and(overstep, active_mask));

        // Update candidate error = signed_r / t on valid non-overstepped lanes
        v128_t valid = wasm_v128_andnot(active_mask, overstep);
        v128_t err = wasm_f32x4_div(signed_r, wasm_f32x4_max(t, splat(1e-4f)));
        v128_t better = wasm_v128_and(valid, wasm_f32x4_lt(err, cand_err));
        cand_err = wasm_v128_bitselect(err, cand_err, better);
        cand_t = wasm_v128_bitselect(t, cand_t, better);

        // Cone termination: err < pixel_radius
        v128_t hit_now = wasm_v128_and(valid, wasm_f32x4_lt(signed_r, wasm_f32x4_mul(vpix, t)));
        hit_mask = wasm_v128_or(hit_mask, hit_now);
        final_d = wasm_v128_bitselect(signed_r, final_d, hit_now);

        // Next step: conservative (1.0) after overstep, omega otherwise
        v128_t mult = wasm_v128_bitselect(splat(1.0f), vomega, overstep);
        v128_t next_step = wasm_f32x4_mul(wasm_f32x4_max(signed_r, vzero), mult);
        next_step = wasm_f32x4_max(next_step, splat(1e-4f));

        step_len = wasm_v128_bitselect(splat(0.0f), next_step, overstep);
        prev_radius = wasm_v128_bitselect(splat(0.0f), abs_r, overstep);

        // Advance active non-hit lanes
        active_mask = wasm_v128_andnot(active_mask, hit_now);
        v128_t t_next = wasm_f32x4_add(t, next_step);
        t = wasm_v128_bitselect(t_next, t, active_mask);

        v128_t oob = wasm_f32x4_gt(t, vt_max);
        active_mask = wasm_v128_andnot(active_mask, oob);
    }

    // Use best candidate t if cone nearly touched
    v128_t best_t = wasm_v128_bitselect(t, cand_t, hit_mask);
    return TracePacketResult{best_t, final_d, hit_mask, steps};
}

Vec3x4 estimate_normal4(const SdfProgram& prog, const Vec3x4& p, float eps) {
    // Tetrahedron finite differences (4 evaluations for all 4 rays in packet)
    const v128_t e = splat(eps);
    const v128_t ne = splat(-eps);

    v128_t d0 = eval_rpn_sdf4(prog, Vec3x4{wasm_f32x4_add(p.x, e), wasm_f32x4_add(p.y, ne), wasm_f32x4_add(p.z, ne)});
    v128_t d1 = eval_rpn_sdf4(prog, Vec3x4{wasm_f32x4_add(p.x, ne), wasm_f32x4_add(p.y, ne), wasm_f32x4_add(p.z, e)});
    v128_t d2 = eval_rpn_sdf4(prog, Vec3x4{wasm_f32x4_add(p.x, ne), wasm_f32x4_add(p.y, e), wasm_f32x4_add(p.z, ne)});
    v128_t d3 = eval_rpn_sdf4(prog, Vec3x4{wasm_f32x4_add(p.x, e), wasm_f32x4_add(p.y, e), wasm_f32x4_add(p.z, e)});

    v128_t nx = wasm_f32x4_add(wasm_f32x4_sub(d0, d1), wasm_f32x4_sub(d3, d2));
    v128_t ny = wasm_f32x4_add(wasm_f32x4_sub(d2, d0), wasm_f32x4_sub(d3, d1));
    v128_t nz = wasm_f32x4_add(wasm_f32x4_sub(d1, d0), wasm_f32x4_sub(d3, d2));
    v128_t inv_l = wasm_f32x4_div(splat(1.0f), wasm_f32x4_max(length3(nx, ny, nz), splat(1e-6f)));

    return Vec3x4{wasm_f32x4_mul(nx, inv_l), wasm_f32x4_mul(ny, inv_l), wasm_f32x4_mul(nz, inv_l)};
}

v128_t soft_shadow4(const SdfProgram& prog, const Vec3x4& ro, const Vec3x4& rd, float t_min, float t_max, float k) {
    v128_t res = splat(1.0f);
    v128_t t = splat(t_min);
    v128_t vk = splat(k);
    for (int i = 0; i < 16; ++i) {
        Vec3x4 p{
            wasm_f32x4_add(ro.x, wasm_f32x4_mul(rd.x, t)),
            wasm_f32x4_add(ro.y, wasm_f32x4_mul(rd.y, t)),
            wasm_f32x4_add(ro.z, wasm_f32x4_mul(rd.z, t)),
        };
        v128_t h = eval_rpn_sdf4(prog, p);
        v128_t ratio = wasm_f32x4_div(wasm_f32x4_mul(vk, h), t);
        res = wasm_f32x4_min(res, ratio);
        t = wasm_f32x4_add(t, wasm_f32x4_min(wasm_f32x4_max(h, splat(0.02f)), splat(0.35f)));
        if (wasm_i32x4_all_true(wasm_f32x4_gt(t, splat(t_max)))) break;
    }
    return clamp01(res);
}

v128_t ambient_occlusion4(const SdfProgram& prog, const Vec3x4& p, const Vec3x4& n) {
    v128_t occ = splat(0.0f);
    float sca = 1.0f;
    for (int i = 0; i < 4; ++i) {
        float h = 0.03f + 0.11f * static_cast<float>(i);
        v128_t vh = splat(h);
        Vec3x4 q{
            wasm_f32x4_add(p.x, wasm_f32x4_mul(n.x, vh)),
            wasm_f32x4_add(p.y, wasm_f32x4_mul(n.y, vh)),
            wasm_f32x4_add(p.z, wasm_f32x4_mul(n.z, vh)),
        };
        v128_t d = eval_rpn_sdf4(prog, q);
        occ = wasm_f32x4_add(occ, wasm_f32x4_mul(wasm_f32x4_sub(vh, d), splat(sca)));
        sca *= 0.65f;
    }
    return clamp01(wasm_f32x4_sub(splat(1.0f), wasm_f32x4_mul(occ, splat(1.6f))));
}
