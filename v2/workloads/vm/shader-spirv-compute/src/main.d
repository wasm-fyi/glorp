module main;

import spirv_types;
import workgroup;
import shaders;

@nogc nothrow:

private __gshared SpirvVM g_vm;

pragma(inline, true)
private ulong fnv1a64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

pragma(inline, true)
private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
private uint floatBits(float f) {
    return *cast(uint*)&f;
}

extern(C) ulong benchmark() {
    SpirvVM* vm = &g_vm;
    vm.total_insts = 0;
    vm.total_barriers = 0;

    ulong rng = 0x243f6a8885a308d3UL;
    for (uint i = 0; i < SSBO_SIZE * 4; i++) {
        ulong r = splitmix64(rng);
        // Clean deterministic floats in [-1.5, 2.5] with zero NaN/denormal risk
        int q0 = cast(int)((r & 0xFF) - 64);
        int q1 = cast(int)(((r >> 8) & 0xFF) - 96);
        vm.ssbo0[i] = cast(float)q0 * 0.015625f;
        vm.ssbo1[i] = cast(float)q1 * 0.015625f + 0.5f;
        vm.ssbo_out[i] = 0.0f;
    }

    // Dispatch all 3 SPIR-V compute shaders across 16 workgroups (256 invocations each)
    dispatch_compute(vm, SHADER_WG_SCAN.ptr, cast(uint)SHADER_WG_SCAN.length, 16);
    dispatch_compute(vm, SHADER_TILE_FILTER.ptr, cast(uint)SHADER_TILE_FILTER.length, 16);
    dispatch_compute(vm, SHADER_BRDF_DOT.ptr, cast(uint)SHADER_BRDF_DOT.length, 16);

    // Self-check workgroup 0 inclusive scan invariant against scalar prefix sum
    float scalar_sum = 0.0f;
    for (uint i = 0; i < 16; i++) {
        scalar_sum += vm.ssbo0[i];
    }
    float diff = vm.ssbo_out[15] - scalar_sum;
    if (diff < -1e-4f || diff > 1e-4f) {
        return 0xDEAD0001UL;
    }

    ulong h = 14695981039346656037UL;
    h = fnv1a64(h, vm.total_insts);
    h = fnv1a64(h, vm.total_barriers);
    for (uint i = 0; i < 768; i++) {
        uint bits = floatBits(vm.ssbo_out[i]);
        // Normalize -0.0f to +0.0f for bit-exact determinism
        if (bits == 0x80000000U) bits = 0;
        h = fnv1a64(h, bits);
    }
    return h;
}
