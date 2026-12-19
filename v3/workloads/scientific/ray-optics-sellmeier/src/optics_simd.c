#include <stdint.h>
#include <wasm_simd128.h>

/* Forward declarations of Nim-exported optical surface stepper */
typedef struct OpticalSurface OpticalSurface;
typedef struct RayState RayState;

extern double stepSingleSurfaceIdxC(
    OpticalSurface *surfs,
    int32_t idx,
    double nCurr,
    double lambdaUm,
    RayState *ray);

/*
 * Wasm 3.0 tail-call (`return_call`) recursive propagation across the optical
 * lens surface stack from idx = 0 .. nSurfs - 1.
 */
void optics_trace_surface_chain_tail(
    OpticalSurface *surfs,
    int32_t nSurfs,
    int32_t idx,
    double nCurr,
    double lambdaUm,
    RayState *ray)
{
    if (idx >= nSurfs) {
        return;
    }
    double nNext = stepSingleSurfaceIdxC(surfs, idx, nCurr, lambdaUm, ray);
    __attribute__((musttail))
    return optics_trace_surface_chain_tail(surfs, nSurfs, idx + 1, nNext, lambdaUm, ray);
}

/*
 * Wasm 3.0 relaxed-simd 4-ray-packet even-aspheric polynomial evaluator:
 *   sag_poly = r^4 * (a4 + r^2 * (a6 + r^2 * a8))
 */
void optics_aspheric_sag_batch4(
    const float *r2_ptr,
    float a4,
    float a6,
    float a8,
    float *out_ptr)
{
    v128_t vr2 = wasm_v128_load(r2_ptr);
    v128_t vr4 = wasm_f32x4_mul(vr2, vr2);
    v128_t va4 = wasm_f32x4_splat(a4);
    v128_t va6 = wasm_f32x4_splat(a6);
    v128_t va8 = wasm_f32x4_splat(a8);

    v128_t p = wasm_f32x4_relaxed_madd(vr2, va8, va6);
    p = wasm_f32x4_relaxed_madd(vr2, p, va4);
    v128_t sag = wasm_f32x4_mul(vr4, p);
    wasm_v128_store(out_ptr, sag);
}
