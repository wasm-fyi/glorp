module d3q27;

nothrow @nogc:

enum size_t NX = 32;
enum size_t NY = 24;
enum size_t NZ = 24;
enum size_t NCELLS = NX * NY * NZ; // 18,432 cells
enum size_t Q = 27;

// Tensor-product indexing: q = (cz + 1) * 9 + (cy + 1) * 3 + (cx + 1)
// Opposite direction of q is always (26 - q).
immutable int[Q] CX = [
    -1, 0, 1, -1, 0, 1, -1, 0, 1,
    -1, 0, 1, -1, 0, 1, -1, 0, 1,
    -1, 0, 1, -1, 0, 1, -1, 0, 1
];

immutable int[Q] CY = [
    -1, -1, -1, 0, 0, 0, 1, 1, 1,
    -1, -1, -1, 0, 0, 0, 1, 1, 1,
    -1, -1, -1, 0, 0, 0, 1, 1, 1
];

immutable int[Q] CZ = [
    -1, -1, -1, -1, -1, -1, -1, -1, -1,
     0,  0,  0,  0,  0,  0,  0,  0,  0,
     1,  1,  1,  1,  1,  1,  1,  1,  1
];

immutable double[Q] W = [
    1.0/216.0, 1.0/54.0, 1.0/216.0, 1.0/54.0, 2.0/27.0, 1.0/54.0, 1.0/216.0, 1.0/54.0, 1.0/216.0,
    1.0/54.0,  2.0/27.0, 1.0/54.0,  2.0/27.0, 8.0/27.0, 2.0/27.0, 1.0/54.0,  2.0/27.0, 1.0/54.0,
    1.0/216.0, 1.0/54.0, 1.0/216.0, 1.0/54.0, 2.0/27.0, 1.0/54.0, 1.0/216.0, 1.0/54.0, 1.0/216.0
];

// Ultra-low viscosity high-Re regime (Re ~ 6000 where BGK diverges)
enum double NU0 = 2.5e-4;
enum double CS2 = 1.0 / 3.0;
enum double SMAGORINSKY_CS = 0.14;
enum double U_INLET = 0.085;

// Cell flags
enum ubyte CELL_FLUID = 0;
enum ubyte CELL_SOLID = 1;
enum ubyte CELL_INLET = 2;
enum ubyte CELL_OUTLET = 3;

// Memory64 27-population Structure-of-Arrays (SoA) ping-pong volumes (~8 MB in BSS)
__gshared double[NCELLS][Q] fA = 0.0;
__gshared double[NCELLS][Q] fB = 0.0;

// Macroscopic fields cached after each collision step
__gshared double[NCELLS] rhoField = 0.0;
__gshared double[NCELLS] uxField = 0.0;
__gshared double[NCELLS] uyField = 0.0;
__gshared double[NCELLS] uzField = 0.0;
__gshared ubyte[NCELLS] cellType = 0;

// Aerodynamic Momentum Exchange Method (MEM) accumulators on immersed bluff body
__gshared double memForceX = 0.0;
__gshared double memForceY = 0.0;
__gshared double memForceZ = 0.0;

pragma(inline, true)
size_t cellIndex(size_t x, size_t y, size_t z) {
    return (z * NY + y) * NX + x;
}

pragma(inline, true)
size_t oppositeDir(size_t q) {
    return 26 - q;
}

/// Exact 3D factorized Maxwell-Boltzmann equilibrium in D3Q27 (exact up to O(u^6) tensor product!)
void computeEquilibrium(double rho, double ux, double uy, double uz, double* feq) {
    // 1D Gaussian central-moment equilibria: m0 = 1, m1 = 0, m2 = cs^2 = 1/3
    // Unshifted 1D raw moments: r0 = 1, r1 = u, r2 = 1/3 + u^2
    // 1D weights: p0 = 2/3 - u^2, p+ = 0.5*(1/3 + u^2 + u), p- = 0.5*(1/3 + u^2 - u)
    double[3] px = void;
    double[3] py = void;
    double[3] pz = void;

    const double ux2 = ux * ux;
    const double uy2 = uy * uy;
    const double uz2 = uz * uz;

    px[0] = 0.5 * (CS2 + ux2 - ux);
    px[1] = (2.0 / 3.0) - ux2;
    px[2] = 0.5 * (CS2 + ux2 + ux);

    py[0] = 0.5 * (CS2 + uy2 - uy);
    py[1] = (2.0 / 3.0) - uy2;
    py[2] = 0.5 * (CS2 + uy2 + uy);

    pz[0] = 0.5 * (CS2 + uz2 - uz);
    pz[1] = (2.0 / 3.0) - uz2;
    pz[2] = 0.5 * (CS2 + uz2 + uz);

    size_t q = 0;
    for (size_t k = 0; k < 3; k++) {
        const double rz = rho * pz[k];
        for (size_t j = 0; j < 3; j++) {
            const double ryz = rz * py[j];
            feq[q + 0] = ryz * px[0];
            feq[q + 1] = ryz * px[1];
            feq[q + 2] = ryz * px[2];
            q += 3;
        }
    }
}
