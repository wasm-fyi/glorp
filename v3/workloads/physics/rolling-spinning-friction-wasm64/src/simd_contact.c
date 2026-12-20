#include "friction.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

/* Multi-value return helper for 2D friction cone clamping */
__attribute__((noinline))
PairF32 clamp_2d_cone(float x, float y, float radius) {
    float mag2 = x * x + y * y;
    if (mag2 <= radius * radius) {
        return (PairF32){x, y};
    }
    if (mag2 < 1e-16f) {
        return (PairF32){0.0f, 0.0f};
    }
    float inv = radius / sqrtf(mag2);
    return (PairF32){x * inv, y * inv};
}

void simd_integrate_bodies(Body *bodies, int count, Vec3 gravity, float dt) {
    const v128_t v_g = wasm_f32x4_make(gravity.x * dt, gravity.y * dt, gravity.z * dt, 0.0f);
    const v128_t v_dt = wasm_f32x4_splat(dt);
    const v128_t v_damp = wasm_f32x4_splat(0.9992f);

    for (int i = 0; i < count; i++) {
        Body *b = &bodies[i];
        if (b->fixed || b->inv_mass <= 0.0f) continue;

        /* 4-lane SIMD velocity + position integration */
        v128_t vel = wasm_f32x4_make(b->vel.x, b->vel.y, b->vel.z, 0.0f);
        vel = wasm_f32x4_mul(wasm_f32x4_add(vel, v_g), v_damp);

        v128_t pos = wasm_f32x4_make(b->pos.x, b->pos.y, b->pos.z, 0.0f);
        pos = wasm_f32x4_add(pos, wasm_f32x4_mul(vel, v_dt));

        float v_arr[4], p_arr[4];
        wasm_v128_store(v_arr, vel);
        wasm_v128_store(p_arr, pos);
        b->vel = (Vec3){v_arr[0], v_arr[1], v_arr[2]};
        b->pos = (Vec3){p_arr[0], p_arr[1], p_arr[2]};

        v128_t om = wasm_f32x4_make(b->omega.x, b->omega.y, b->omega.z, 0.0f);
        om = wasm_f32x4_mul(om, v_damp);
        float o_arr[4];
        wasm_v128_store(o_arr, om);
        b->omega = (Vec3){o_arr[0], o_arr[1], o_arr[2]};

        /* Quaternion exponential map */
        Quat q = b->quat;
        float dq_x = 0.5f * ( b->omega.x * q.w + b->omega.y * q.z - b->omega.z * q.y);
        float dq_y = 0.5f * (-b->omega.x * q.z + b->omega.y * q.w + b->omega.z * q.x);
        float dq_z = 0.5f * ( b->omega.x * q.y - b->omega.y * q.x + b->omega.z * q.w);
        float dq_w = 0.5f * (-b->omega.x * q.x - b->omega.y * q.y - b->omega.z * q.z);
        v128_t vq = wasm_f32x4_make(q.x + dq_x * dt, q.y + dq_y * dt, q.z + dq_z * dt, q.w + dq_w * dt);
        v128_t sq = wasm_f32x4_mul(vq, vq);
        float q2_arr[4];
        wasm_v128_store(q2_arr, sq);
        float n2 = q2_arr[0] + q2_arr[1] + q2_arr[2] + q2_arr[3];
        float inv_n = 1.0f / sqrtf(n2 > 1e-12f ? n2 : 1.0f);
        vq = wasm_f32x4_mul(vq, wasm_f32x4_splat(inv_n));
        float q_out[4];
        wasm_v128_store(q_out, vq);
        b->quat = (Quat){q_out[0], q_out[1], q_out[2], q_out[3]};
    }
}

uint64_t simd_hash_bodies(const Body *bodies, int count, uint64_t seed) {
    uint64_t h = seed;
    const v128_t sc = wasm_f32x4_splat(8192.0f);
    for (int i = 0; i < count; i++) {
        v128_t vp = wasm_f32x4_make(bodies[i].pos.x, bodies[i].pos.y, bodies[i].pos.z, bodies[i].vel.x);
        v128_t vo = wasm_f32x4_make(bodies[i].omega.x, bodies[i].omega.y, bodies[i].omega.z, bodies[i].vel.z);
        v128_t qp = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vp, sc));
        v128_t qo = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(vo, sc));
        int32_t ap[4], ao[4];
        wasm_v128_store(ap, qp);
        wasm_v128_store(ao, qo);
        for (int k = 0; k < 4; k++) {
            uint64_t mix = ((uint64_t)(uint32_t)ap[k] << 32) | (uint32_t)ao[k];
            h ^= mix;
            h *= 1099511628211ULL;
        }
    }
    return h;
}
