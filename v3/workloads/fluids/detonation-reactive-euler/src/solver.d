module solver;

import math_det;
import eos;
import weno5;
import chemistry;

nothrow @nogc:

// 2D Cellular Detonation Chamber Dimensions
enum uint NX = 96;          // Interior streamwise cells
enum uint NY = 32;          // Interior transverse cells
enum uint NG = 3;           // Ghost cells on each side (WENO5 requires 3)
enum uint TX = NX + 2 * NG; // 102
enum uint TY = NY + 2 * NG; // 38
enum uint NCELLS = TX * TY; // 3876 cells
enum uint NSTEPS = 44;      // Strang-split SSP-RK3 time steps

enum float DX = 0.125f;
enum float DY = 0.125f;
enum float INV_DX = 8.0f;
enum float INV_DY = 8.0f;
enum float CFL = 0.42f;

// External Wasm 3.0 relaxed-SIMD C kernels (Memory 0)
extern(C) {
    float simd_max_wavespeed(const float* rho, const float* u, const float* v, const float* p, uint count);
    void simd_ssp_rk3_blend(
        float* dst, const float* u0, const float* u1, const float* rhs,
        float c0, float c1, float cdt, float floorVal, uint count
    );
    ulong simd_hash_fields(
        const float* r, const float* ru, const float* rv, const float* rE, const float* rZ,
        uint count, ulong seed
    );
}

// External Wasm 3.0 multi-memory (Memory 1) Soot-Foil & Telemetry Arena
// Merged at link time via wasm-merge with src/soot_foil_mem.wat
pragma(mangle, "foil_reset")
extern(C) void foil_reset(uint nx, uint ny);

pragma(mangle, "foil_record_cell")
extern(C) void foil_record_cell(uint idx, float pressure, float vorticityAbs);

pragma(mangle, "foil_record_step")
extern(C) void foil_record_step(uint step, float dt, float frontX, float peakP, float burnedMass);

pragma(mangle, "foil_digest")
extern(C) ulong foil_digest(uint nx, uint ny, uint nsteps);

// Static Memory64 arena buffers (Struct-of-Arrays for SIMD vectorization, zero-init in BSS)
struct GridSOA {
    float[NCELLS] r  = 0.0f;
    float[NCELLS] ru = 0.0f;
    float[NCELLS] rv = 0.0f;
    float[NCELLS] rE = 0.0f;
    float[NCELLS] rZ = 0.0f;
}

struct PrimSOA {
    float[NCELLS] r = 0.0f;
    float[NCELLS] u = 0.0f;
    float[NCELLS] v = 0.0f;
    float[NCELLS] p = 0.0f;
    float[NCELLS] Z = 0.0f;
}

__gshared GridSOA gU0;
__gshared GridSOA gU1;
__gshared GridSOA gU2;
__gshared GridSOA gRHS;
__gshared PrimSOA gW;
__gshared Cons[TX + 1] gFluxX = Cons(0.0f, 0.0f, 0.0f, 0.0f, 0.0f);
__gshared Cons[TY + 1] gFluxY = Cons(0.0f, 0.0f, 0.0f, 0.0f, 0.0f);

pragma(inline, true)
uint idx(uint i, uint j) {
    return j * TX + i;
}

pragma(inline, true)
Cons loadCons(ref const GridSOA g, uint k) {
    Cons U;
    U.r  = g.r[k];
    U.ru = g.ru[k];
    U.rv = g.rv[k];
    U.rE = g.rE[k];
    U.rZ = g.rZ[k];
    return U;
}

pragma(inline, true)
void storeCons(ref GridSOA g, uint k, const Cons U) {
    g.r[k]  = U.r;
    g.ru[k] = U.ru;
    g.rv[k] = U.rv;
    g.rE[k] = U.rE;
    g.rZ[k] = U.rZ;
}

pragma(inline, true)
Prim loadPrim(uint k) {
    Prim W;
    W.r = gW.r[k];
    W.u = gW.u[k];
    W.v = gW.v[k];
    W.p = gW.p[k];
    W.Z = gW.Z[k];
    return W;
}

// Fill ghost halos: periodic in transverse Y, zero-gradient outflow on left X,
// quiescent unburned gas on right X.
void applyBoundaries(ref GridSOA U) {
    // 1. Transverse Y periodic boundaries
    for (uint i = NG; i < NG + NX; i++) {
        for (uint g = 0; g < NG; g++) {
            uint srcTop = idx(i, NG + NY - NG + g);
            uint dstBot = idx(i, g);
            storeCons(U, dstBot, loadCons(U, srcTop));

            uint srcBot = idx(i, NG + g);
            uint dstTop = idx(i, NG + NY + g);
            storeCons(U, dstTop, loadCons(U, srcBot));
        }
    }

    // 2. Streamwise X boundaries (across full TY including Y ghosts)
    Prim W_amb;
    W_amb.r = RHO_0;
    W_amb.u = 0.0f;
    W_amb.v = 0.0f;
    W_amb.p = P_0;
    W_amb.Z = Z_0;
    Cons U_amb = primToCons(W_amb);

    for (uint j = 0; j < TY; j++) {
        Cons U_left = loadCons(U, idx(NG, j));
        for (uint g = 0; g < NG; g++) {
            storeCons(U, idx(g, j), U_left);
            storeCons(U, idx(NG + NX + g, j), U_amb);
        }
    }
}

void updatePrimitives(ref const GridSOA U) {
    for (uint k = 0; k < NCELLS; k++) {
        Prim W = consToPrim(loadCons(U, k));
        gW.r[k] = W.r;
        gW.u[k] = W.u;
        gW.v[k] = W.v;
        gW.p[k] = W.p;
        gW.Z[k] = W.Z;
    }
}

// Initialize 2D ZND Detonation Profile with Multi-Mode Transverse Perturbations
// to trigger cellular triple-point / Mach-stem detonation waves!
void initCellularDetonation(const CJParams cj) {
    const float shockX = 22.0f * DX;
    const float invLy = 6.283185307179586f / (cast(float)NY * DY);

    for (uint j = 0; j < TY; j++) {
        float y = (cast(float)j - cast(float)NG + 0.5f) * DY;
        // Multi-mode transverse shock ripple + density pocket to seed Mach stems
        float ripple = 0.22f * DX * cosf_det(2.0f * y * invLy)
                     + 0.14f * DX * sinf_det(3.0f * y * invLy + 0.7f);
        float xFront = shockX + ripple;

        for (uint i = 0; i < TX; i++) {
            float x = (cast(float)i - cast(float)NG + 0.5f) * DX;
            Prim W;
            if (x > xFront) {
                // Unburned quiescent gas ahead of shock with localized perturbation pocket
                float dxP = x - (shockX + 6.0f * DX);
                float dyP = y - 0.5f * cast(float)NY * DY;
                float pocket = expf_det(-6.0f * (dxP * dxP + dyP * dyP));
                W.r = RHO_0 * (1.0f + 0.18f * pocket * cosf_det(2.0f * y * invLy));
                W.u = 0.0f;
                W.v = 0.08f * pocket * sinf_det(2.0f * y * invLy);
                W.p = P_0;
                W.Z = Z_0;
            } else {
                // Smooth ZND reaction-zone profile transitioning from von Neumann spike
                // at x = xFront to equilibrium Chapman-Jouguet burned products behind it
                float dist = xFront - x;
                float decay = expf_det(-dist * 1.6f);
                W.r = cj.rhoCJ + (cj.rhoVN - cj.rhoCJ) * decay;
                W.p = cj.pCJ + (cj.pVN - cj.pCJ) * decay;
                W.u = cj.uCJ + (cj.uVN - cj.uCJ) * decay;
                W.v = 0.12f * decay * sinf_det(2.0f * y * invLy);
                W.Z = decay; // Reactant burns smoothly 1 -> 0 behind leading shock
            }
            storeCons(gU0, idx(i, j), primToCons(W));
        }
    }
    applyBoundaries(gU0);
    updatePrimitives(gU0);
}

// Compute 2D WENO5-Z + HLLC Hyperbolic Flux Divergence RHS = -(dF/dx + dG/dy)
void computeHyperbolicRHS(ref GridSOA U, ref GridSOA rhs) {
    applyBoundaries(U);
    updatePrimitives(U);

    // Zero interior RHS
    for (uint k = 0; k < NCELLS; k++) {
        rhs.r[k]  = 0.0f;
        rhs.ru[k] = 0.0f;
        rhs.rv[k] = 0.0f;
        rhs.rE[k] = 0.0f;
        rhs.rZ[k] = 0.0f;
    }

    // 1. X-direction sweeps (each row j in [NG .. NG + NY))
    for (uint j = NG; j < NG + NY; j++) {
        uint rowBase = j * TX;
        // Interfaces f = NG-1 .. NG+NX-1 (interface f lies between cell f and f+1)
        for (uint f = NG - 1; f < NG + NX; f++) {
            Prim wL = weno5ReconstructPrim(
                loadPrim(rowBase + f - 2),
                loadPrim(rowBase + f - 1),
                loadPrim(rowBase + f),
                loadPrim(rowBase + f + 1),
                loadPrim(rowBase + f + 2)
            );
            Prim wR = weno5ReconstructPrim(
                loadPrim(rowBase + f + 3),
                loadPrim(rowBase + f + 2),
                loadPrim(rowBase + f + 1),
                loadPrim(rowBase + f),
                loadPrim(rowBase + f - 1)
            );
            gFluxX[f] = hllcFlux(wL, wR, true);
        }
        for (uint i = NG; i < NG + NX; i++) {
            uint k = rowBase + i;
            Cons Fp = gFluxX[i];
            Cons Fm = gFluxX[i - 1];
            rhs.r[k]  = -(Fp.r  - Fm.r)  * INV_DX;
            rhs.ru[k] = -(Fp.ru - Fm.ru) * INV_DX;
            rhs.rv[k] = -(Fp.rv - Fm.rv) * INV_DX;
            rhs.rE[k] = -(Fp.rE - Fm.rE) * INV_DX;
            rhs.rZ[k] = -(Fp.rZ - Fm.rZ) * INV_DX;
        }
    }

    // 2. Y-direction sweeps (each column i in [NG .. NG + NX))
    for (uint i = NG; i < NG + NX; i++) {
        for (uint f = NG - 1; f < NG + NY; f++) {
            Prim wL = weno5ReconstructPrim(
                loadPrim(idx(i, f - 2)),
                loadPrim(idx(i, f - 1)),
                loadPrim(idx(i, f)),
                loadPrim(idx(i, f + 1)),
                loadPrim(idx(i, f + 2))
            );
            Prim wR = weno5ReconstructPrim(
                loadPrim(idx(i, f + 3)),
                loadPrim(idx(i, f + 2)),
                loadPrim(idx(i, f + 1)),
                loadPrim(idx(i, f)),
                loadPrim(idx(i, f - 1))
            );
            gFluxY[f] = hllcFlux(wL, wR, false);
        }
        for (uint j = NG; j < NG + NY; j++) {
            uint k = idx(i, j);
            Cons Gp = gFluxY[j];
            Cons Gm = gFluxY[j - 1];
            rhs.r[k]  -= (Gp.r  - Gm.r)  * INV_DY;
            rhs.ru[k] -= (Gp.ru - Gm.ru) * INV_DY;
            rhs.rv[k] -= (Gp.rv - Gm.rv) * INV_DY;
            rhs.rE[k] -= (Gp.rE - Gm.rE) * INV_DY;
            rhs.rZ[k] -= (Gp.rZ - Gm.rZ) * INV_DY;
        }
    }
}

// Vectorized SSP-RK3 stage update using Wasm 3.0 relaxed-SIMD kernel
void combineRKStage(ref GridSOA dst, ref const GridSOA a, ref const GridSOA b, ref const GridSOA rhs,
                    float ca, float cb, float cdt) {
    simd_ssp_rk3_blend(dst.r.ptr,  a.r.ptr,  b.r.ptr,  rhs.r.ptr,  ca, cb, cdt, RHO_MIN, NCELLS);
    simd_ssp_rk3_blend(dst.ru.ptr, a.ru.ptr, b.ru.ptr, rhs.ru.ptr, ca, cb, cdt, -1.0e9f, NCELLS);
    simd_ssp_rk3_blend(dst.rv.ptr, a.rv.ptr, b.rv.ptr, rhs.rv.ptr, ca, cb, cdt, -1.0e9f, NCELLS);
    simd_ssp_rk3_blend(dst.rE.ptr, a.rE.ptr, b.rE.ptr, rhs.rE.ptr, ca, cb, cdt, P_MIN * INV_GM1, NCELLS);
    simd_ssp_rk3_blend(dst.rZ.ptr, a.rZ.ptr, b.rZ.ptr, rhs.rZ.ptr, ca, cb, cdt, 0.0f, NCELLS);
}

// Apply stiff Arrhenius chemistry operator across all interior cells
ChemStats applyChemistryStep(ref GridSOA U, float dt) {
    ChemStats st;
    st.totalHeatReleased = 0.0f;
    st.stiffSubsteps = 0;
    st.ignitedCells = 0;

    for (uint j = NG; j < NG + NY; j++) {
        uint rowBase = j * TX;
        for (uint i = NG; i < NG + NX; i++) {
            uint k = rowBase + i;
            Cons cell = loadCons(U, k);
            uint subs = 0;
            float qRel = integrateCellChemistry(cell, dt, subs);
            if (subs > 0) {
                st.stiffSubsteps += subs;
                st.ignitedCells++;
                st.totalHeatReleased += qRel;
                storeCons(U, k, cell);
            }
        }
    }
    return st;
}

// Record peak soot-foil pressure & vorticity into Memory 1 (multi-memory)
void recordSootFoil(uint step, float dt) {
    updatePrimitives(gU0);
    float peakP = 0.0f;
    float frontX = 0.0f;
    float burnedMass = 0.0f;

    for (uint j = NG; j < NG + NY; j++) {
        uint jj = j - NG;
        for (uint i = NG; i < NG + NX; i++) {
            uint ii = i - NG;
            uint k = idx(i, j);
            float p = gW.p[k];
            // Central-difference vorticity magnitude |dv/dx - du/dy| (highlights triple points!)
            float dvdx = (gW.v[idx(i + 1, j)] - gW.v[idx(i - 1, j)]) * (0.5f * INV_DX);
            float dudy = (gW.u[idx(i, j + 1)] - gW.u[idx(i, j - 1)]) * (0.5f * INV_DY);
            float vort = fabsf_det(dvdx - dudy);

            foil_record_cell(jj * NX + ii, p, vort);

            if (p > peakP) peakP = p;
            if (p > P_0 * 3.0f) {
                float xPos = (cast(float)ii + 0.5f) * DX;
                if (xPos > frontX) frontX = xPos;
            }
            burnedMass += gW.r[k] * (1.0f - gW.Z[k]) * DX * DY;
        }
    }
    foil_record_step(step, dt, frontX, peakP, burnedMass);
}

// Run complete 2D cellular detonation simulation and return 64-bit checksum
ulong runDetonationSimulation() {
    foil_reset(NX, NY);
    CJParams cj = computeCJParams();
    initCellularDetonation(cj);

    ulong totalSubsteps = 0;
    float totalChemHeat = 0.0f;

    for (uint step = 0; step < NSTEPS; step++) {
        // Compute CFL-stable timestep via Wasm 3.0 relaxed-SIMD wave-speed max
        updatePrimitives(gU0);
        float maxWave = simd_max_wavespeed(gW.r.ptr, gW.u.ptr, gW.v.ptr, gW.p.ptr, NCELLS);
        float dt = CFL * DX / fmaxf_det(maxWave, 1.0f);
        if (dt > 0.015f) dt = 0.015f;

        // Strang Operator Splitting:
        //   1. Half-step stiff Arrhenius chemistry L_chem(dt/2)
        ChemStats s1 = applyChemistryStep(gU0, 0.5f * dt);
        totalSubsteps += s1.stiffSubsteps;
        totalChemHeat += s1.totalHeatReleased;

        //   2. Full-step 3rd-order SSP-RK3 WENO5-Z + HLLC Hydrodynamics L_hydro(dt)
        //      Stage 1: U1 = U0 + dt * L(U0)
        computeHyperbolicRHS(gU0, gRHS);
        combineRKStage(gU1, gU0, gU0, gRHS, 1.0f, 0.0f, dt);

        //      Stage 2: U2 = 3/4 * U0 + 1/4 * U1 + 1/4 * dt * L(U1)
        computeHyperbolicRHS(gU1, gRHS);
        combineRKStage(gU2, gU0, gU1, gRHS, 0.75f, 0.25f, 0.25f * dt);

        //      Stage 3: U0 = 1/3 * U0 + 2/3 * U2 + 2/3 * dt * L(U2)
        computeHyperbolicRHS(gU2, gRHS);
        combineRKStage(gU0, gU0, gU2, gRHS, 0.33333334f, 0.66666667f, 0.66666667f * dt);

        //   3. Half-step stiff Arrhenius chemistry L_chem(dt/2)
        ChemStats s2 = applyChemistryStep(gU0, 0.5f * dt);
        totalSubsteps += s2.stiffSubsteps;
        totalChemHeat += s2.totalHeatReleased;

        // Record numerical soot-foil & CJ shock telemetry into Memory 1
        recordSootFoil(step, dt);
    }

    // Combine Memory 0 conservative fields (hashed with vendored xxHash XXH64)
    // with Memory 1 soot-foil digest and stiff kinetics metrics
    ulong hFields = simd_hash_fields(
        gU0.r.ptr, gU0.ru.ptr, gU0.rv.ptr, gU0.rE.ptr, gU0.rZ.ptr,
        NCELLS, 0x4445543330363401UL ^ totalSubsteps
    );
    ulong hFoil = foil_digest(NX, NY, NSTEPS);
    ulong qHeat = cast(ulong)(cast(int)(totalChemHeat * 100.0f));
    ulong finalHash = (hFields ^ (hFoil * 0x9E3779B97F4A7C15UL)) * 1099511628211UL;
    finalHash ^= qHeat + (totalSubsteps << 17);
    return finalHash * 0xBF58476D1CE4E5B9UL;
}
