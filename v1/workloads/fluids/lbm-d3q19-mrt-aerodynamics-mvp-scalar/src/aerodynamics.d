module aerodynamics;

import d3q19;

extern(C) @nogc nothrow:

enum int BODY_BLUFF_CYLINDER = 0;
enum int BODY_AHMED_SLANT    = 1;

struct WakeDiagnostics {
    float meanRho;
    float kineticEnergy;
    float enstrophy;
    float maxVorticity;
    float totalQCriterionPos;
    float meanNuEff;
    int vortexCoreCells;
    float wakeDeficitX;
    float wakeShearY;
}

// Procedurally rasterize 3D bluff aerodynamic bodies into the wind-tunnel domain
int buildBluffBody(LbmGrid* g, int bodyKind) {
    int solidCount = 0;
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            for (int x = 0; x < NX; x++) {
                int idx = cellIdx(x, y, z);
                byte tag = CELL_FLUID;

                if (x == 0) {
                    tag = CELL_INLET;
                } else if (x == NX - 1) {
                    tag = CELL_OUTLET;
                } else if (y == 0 || y == NY - 1 || z == 0 || z == NZ - 1) {
                    tag = CELL_WALL_SLIP;
                } else if (bodyKind == BODY_BLUFF_CYLINDER) {
                    // 3D circular cylinder + rear vortex-shedding splitter plate
                    float dx = cast(float)x - 9.5f;
                    float dy = cast(float)y - 7.5f;
                    float dz = cast(float)z - 7.5f;
                    float r2 = dx * dx + dy * dy;
                    if (r2 <= 6.75f && dz >= -5.2f && dz <= 5.2f) {
                        tag = CELL_SOLID_BODY;
                    } else if (x >= 12 && x <= 14 && y == 7 && z >= 4 && z <= 11) {
                        tag = CELL_SOLID_STRUT;
                    }
                } else {
                    // 3D slanted-back Ahmed reference automotive bluff body (25-degree rear slant)
                    // Length x in [6..15], height y in [4..10], width z in [4..11]
                    if (x >= 6 && x <= 15 && y >= 4 && y <= 10 && z >= 4 && z <= 11) {
                        bool inside = true;
                        // Rounded nose bevel at x = 6
                        if (x == 6 && (y == 4 || y == 10 || z == 4 || z == 11)) {
                            inside = false;
                        }
                        // Slanted rear hatch for x >= 12: top drops by ~0.55*(x - 11)
                        if (x >= 12) {
                            float maxY = 10.0f - 0.65f * cast(float)(x - 11);
                            if (cast(float)y > maxY) {
                                inside = false;
                            }
                        }
                        if (inside) {
                            tag = CELL_SOLID_BODY;
                        }
                    } else if ((x == 8 || x == 13) && y >= 2 && y < 4 && (z == 5 || z == 10)) {
                        // Four underbody mounting stilts
                        tag = CELL_SOLID_STRUT;
                    }
                }

                g.cellType[idx] = tag;
                if (cast(int)tag < 0) {
                    solidCount++;
                }
            }
        }
    }
    return solidCount;
}

// Compute 3D velocity gradient tensor, vorticity (curl u), enstrophy,
// and Hunt's Q-criterion vortex core metric in the bluff-body wake.
void analyzeWake(const LbmGrid* g, WakeDiagnostics* outDiag) {
    float sumRho = 0.0f;
    float sumKE = 0.0f;
    float sumEnstrophy = 0.0f;
    float maxVort = 0.0f;
    float sumQPos = 0.0f;
    float sumNu = 0.0f;
    int fluidCount = 0;
    int vortexCores = 0;

    float wakeUxSum = 0.0f;
    float wakeUyAbsSum = 0.0f;
    int wakeCount = 0;

    for (int z = 1; z < NZ - 1; z++) {
        for (int y = 1; y < NY - 1; y++) {
            for (int x = 1; x < NX - 1; x++) {
                int idx = cellIdx(x, y, z);
                if (cast(int)g.cellType[idx] < 0) continue;

                fluidCount++;
                float r = g.rho[idx];
                float ux = g.ux[idx];
                float uy = g.uy[idx];
                float uz = g.uz[idx];

                sumRho += r;
                sumKE += 0.5f * r * (ux * ux + uy * uy + uz * uz);
                sumNu += g.nuEff[idx];

                // Central finite-difference velocity gradient tensor J_ij = du_i / dx_j
                int xm = idx - 1;
                int xp = idx + 1;
                int ym = idx - NX;
                int yp = idx + NX;
                int zm = idx - NX * NY;
                int zp = idx + NX * NY;

                float duxdx = 0.5f * (g.ux[xp] - g.ux[xm]);
                float duxdy = 0.5f * (g.ux[yp] - g.ux[ym]);
                float duxdz = 0.5f * (g.ux[zp] - g.ux[zm]);

                float duydx = 0.5f * (g.uy[xp] - g.uy[xm]);
                float duydy = 0.5f * (g.uy[yp] - g.uy[ym]);
                float duydz = 0.5f * (g.uy[zp] - g.uy[zm]);

                float duzdx = 0.5f * (g.uz[xp] - g.uz[xm]);
                float duzdy = 0.5f * (g.uz[yp] - g.uz[ym]);
                float duzdz = 0.5f * (g.uz[zp] - g.uz[zm]);

                // Vorticity vector omega = curl(u)
                float wx = duzdy - duydz;
                float wy = duxdz - duzdx;
                float wz = duydx - duxdy;
                float w2 = wx * wx + wy * wy + wz * wz;
                sumEnstrophy += 0.5f * w2;
                float wMag = fastSqrt(w2);
                if (wMag > maxVort) maxVort = wMag;

                // Symmetric strain-rate tensor S_ij and antisymmetric rotation Omega_ij
                float sxy = 0.5f * (duxdy + duydx);
                float sxz = 0.5f * (duxdz + duzdx);
                float syz = 0.5f * (duydz + duzdy);
                float sNorm2 = duxdx * duxdx + duydy * duydy + duzdz * duzdz
                             + 2.0f * (sxy * sxy + sxz * sxz + syz * syz);

                float oxy = 0.5f * (duxdy - duydx);
                float oxz = 0.5f * (duxdz - duzdx);
                float oyz = 0.5f * (duydz - duzdy);
                float oNorm2 = 2.0f * (oxy * oxy + oxz * oxz + oyz * oyz);

                // Q-criterion: Q = 0.5 * (|Omega|^2 - |S|^2) > 0 identifies coherent vortex tubes
                float qCrit = 0.5f * (oNorm2 - sNorm2);
                if (qCrit > 1e-6f) {
                    sumQPos += qCrit;
                    vortexCores++;
                }

                // Downstream wake cross-section probe at x in [17..26]
                if (x >= 17 && x <= 26 && y >= 3 && y <= 12 && z >= 3 && z <= 12) {
                    wakeUxSum += ux;
                    wakeUyAbsSum += (uy >= 0.0f) ? uy : -uy;
                    wakeCount++;
                }
            }
        }
    }

    float invN = (fluidCount > 0) ? (1.0f / cast(float)fluidCount) : 1.0f;
    float invW = (wakeCount > 0) ? (1.0f / cast(float)wakeCount) : 1.0f;

    outDiag.meanRho = sumRho * invN;
    outDiag.kineticEnergy = sumKE;
    outDiag.enstrophy = sumEnstrophy;
    outDiag.maxVorticity = maxVort;
    outDiag.totalQCriterionPos = sumQPos;
    outDiag.meanNuEff = sumNu * invN;
    outDiag.vortexCoreCells = vortexCores;
    outDiag.wakeDeficitX = wakeUxSum * invW;
    outDiag.wakeShearY = wakeUyAbsSum * invW;
}
