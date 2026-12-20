module d3q19;

import ldc.intrinsics;

extern(C) @nogc nothrow:

alias f32x4 = __vector(float[4]);
alias i32x4 = __vector(int[4]);

// 3D Wind-tunnel lattice dimensions (NX multiple of 4 for aligned 4-wide SIMD along X)
enum int NX = 32;
enum int NY = 16;
enum int NZ = 16;
enum int NCELLS = NX * NY * NZ; // 8192 cells
enum int Q = 19;

// Signed cell classification tags (negative values force sign-extension when promoted to int)
enum byte CELL_FLUID        = 0;
enum byte CELL_SOLID_BODY   = -1;
enum byte CELL_SOLID_STRUT  = -2;
enum byte CELL_INLET        = 1;
enum byte CELL_OUTLET       = 2;
enum byte CELL_WALL_SLIP    = 3;

// Standard d'Humieres (2002) D3Q19 discrete velocity ordering:
// 0: (0,0,0)
// 1..6 (axis-aligned): (+1,0,0), (-1,0,0), (0,+1,0), (0,-1,0), (0,0,+1), (0,0,-1)
// 7..18 (face diagonals):
//   7: (+1,+1,0), 8: (-1,+1,0), 9: (+1,-1,0), 10: (-1,-1,0)
//  11: (+1,0,+1), 12: (-1,0,+1), 13: (+1,0,-1), 14: (-1,0,-1)
//  15: (0,+1,+1), 16: (0,-1,+1), 17: (0,+1,-1), 18: (0,-1,-1)
immutable byte[Q] CX = [
     0,  1, -1,  0,  0,  0,  0,
     1, -1,  1, -1,  1, -1,  1, -1,  0,  0,  0,  0
];
immutable byte[Q] CY = [
     0,  0,  0,  1, -1,  0,  0,
     1,  1, -1, -1,  0,  0,  0,  0,  1, -1,  1, -1
];
immutable byte[Q] CZ = [
     0,  0,  0,  0,  0,  1, -1,
     0,  0,  0,  0,  1,  1, -1, -1,  1,  1, -1, -1
];

// Opposite direction index for half-way bounce-back
immutable ubyte[Q] OPP = [
    0,  2,  1,  4,  3,  6,  5,
   10,  9,  8,  7, 14, 13, 12, 11, 18, 17, 16, 15
];

// Packed lattice link descriptors: byte0=cx, byte1=cy, byte2=cz (signed), byte3=opp
private uint packDir(byte cx, byte cy, byte cz, ubyte opp) {
    return (cast(uint)cast(ubyte)cx)
         | ((cast(uint)cast(ubyte)cy) << 8)
         | ((cast(uint)cast(ubyte)cz) << 16)
         | ((cast(uint)opp) << 24);
}

immutable uint[Q] PACKED_DIR = [
    packDir( 0,  0,  0,  0),
    packDir( 1,  0,  0,  2), packDir(-1,  0,  0,  1),
    packDir( 0,  1,  0,  4), packDir( 0, -1,  0,  3),
    packDir( 0,  0,  1,  6), packDir( 0,  0, -1,  5),
    packDir( 1,  1,  0, 10), packDir(-1,  1,  0,  9),
    packDir( 1, -1,  0,  8), packDir(-1, -1,  0,  7),
    packDir( 1,  0,  1, 14), packDir(-1,  0,  1, 13),
    packDir( 1,  0, -1, 12), packDir(-1,  0, -1, 11),
    packDir( 0,  1,  1, 18), packDir( 0, -1,  1, 17),
    packDir( 0,  1, -1, 16), packDir( 0, -1, -1, 15)
];

// D3Q19 Gauss-Hermite quadrature weights
immutable float[Q] W = [
    1.0f / 3.0f,
    1.0f / 18.0f, 1.0f / 18.0f, 1.0f / 18.0f, 1.0f / 18.0f, 1.0f / 18.0f, 1.0f / 18.0f,
    1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f,
    1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f,
    1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f, 1.0f / 36.0f
];

// Contiguous Structure-of-Arrays (SoA) 19-population LBM state
// Explicitly zero-initialized so the static grid resides in .bss rather than bloating .data with NaN patterns.
struct LbmGrid {
    align(16) float[NCELLS][Q] fA = 0.0f;
    align(16) float[NCELLS][Q] fB = 0.0f;
    align(16) float[NCELLS] rho = 0.0f;
    align(16) float[NCELLS] ux = 0.0f;
    align(16) float[NCELLS] uy = 0.0f;
    align(16) float[NCELLS] uz = 0.0f;
    align(16) float[NCELLS] nuEff = 0.0f; // local Smagorinsky effective viscosity
    align(16) byte[NCELLS] cellType = 0;
    int activeBuf = 0; // 0 => fA is current, 1 => fB is current
}

pragma(inline, true)
int cellIdx(int x, int y, int z) {
    return (z * NY + y) * NX + x;
}

pragma(inline, true)
f32x4 splat4(float v) {
    f32x4 r = v;
    return r;
}

pragma(inline, true)
f32x4 load4(const float* p) {
    return *(cast(const f32x4*)p);
}

pragma(inline, true)
void store4(float* p, f32x4 v) {
    *(cast(f32x4*)p) = v;
}

// Compute D3Q19 scalar Maxwell-Boltzmann equilibrium f_eq(i)
float feqScalar(int i, float rho, float ux, float uy, float uz) {
    float cu = cast(float)CX[i] * ux + cast(float)CY[i] * uy + cast(float)CZ[i] * uz;
    float u2 = ux * ux + uy * uy + uz * uz;
    return W[i] * rho * (1.0f + 3.0f * cu + 4.5f * cu * cu - 1.5f * u2);
}

// Initialize all 19 populations in both ping-pong buffers to uniform freestream equilibrium
void initGridUniform(LbmGrid* g, float rho0, float u0x, float u0y, float u0z, float nu0) {
    g.activeBuf = 0;
    f32x4 vRho = splat4(rho0);
    f32x4 vUx = splat4(u0x);
    f32x4 vUy = splat4(u0y);
    f32x4 vUz = splat4(u0z);
    f32x4 vNu = splat4(nu0);

    for (int idx = 0; idx < NCELLS; idx += 4) {
        store4(&g.rho[idx], vRho);
        store4(&g.ux[idx], vUx);
        store4(&g.uy[idx], vUy);
        store4(&g.uz[idx], vUz);
        store4(&g.nuEff[idx], vNu);
    }

    for (int q = 0; q < Q; q++) {
        float eq = feqScalar(q, rho0, u0x, u0y, u0z);
        f32x4 vEq = splat4(eq);
        for (int idx = 0; idx < NCELLS; idx += 4) {
            store4(&g.fA[q][idx], vEq);
            store4(&g.fB[q][idx], vEq);
        }
    }
}

// Deterministic fast sqrt using IEEE-754 LLVM intrinsic (emits f32.sqrt)
pragma(inline, true)
float fastSqrt(float x) {
    if (x <= 0.0f) return 0.0f;
    return llvm_sqrt!float(x);
}
