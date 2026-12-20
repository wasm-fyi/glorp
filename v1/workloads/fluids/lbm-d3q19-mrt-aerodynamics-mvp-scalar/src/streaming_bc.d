module streaming_bc;

import d3q19;

extern(C) @nogc nothrow:

struct AeroForces {
    float dragX;
    float liftY;
    float sideZ;
    int boundaryLinks;
}

// D3Q19 streaming step with half-way bounce-back on immersed solid bluff bodies
// and Momentum Exchange Method (MEM) aerodynamic force integration.
void streamAndBounceBack(LbmGrid* g, AeroForces* forces) {
    auto src = (g.activeBuf == 0) ? &g.fA : &g.fB;
    auto dst = (g.activeBuf == 0) ? &g.fB : &g.fA;

    float fx = 0.0f;
    float fy = 0.0f;
    float fz = 0.0f;
    int links = 0;

    // Copy rest population q = 0 in bulk 4-wide SIMD
    for (int idx = 0; idx < NCELLS; idx += 4) {
        store4(&(*dst)[0][idx], load4(&(*src)[0][idx]));
    }

    // Stream moving populations q = 1..18 with periodic/slip domain wrap & obstacle bounce-back
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            int rowBase = (z * NY + y) * NX;
            for (int x = 0; x < NX; x++) {
                int idx = rowBase + x;
                int tag = cast(int)g.cellType[idx];
                if (tag < 0) {
                    continue;
                }

                for (int q = 1; q < Q; q++) {
                    uint desc = PACKED_DIR[q];
                    int cx = cast(int)cast(byte)(desc & 0xFFu);
                    int cy = cast(int)cast(byte)((desc >> 8) & 0xFFu);
                    int cz = cast(int)cast(byte)((desc >> 16) & 0xFFu);
                    int oppQ = cast(int)(desc >> 24);

                    int nx = x + cx;
                    int ny = y + cy;
                    int nz = z + cz;

                    // Free-slip specular reflection on tunnel walls y=0/NY-1 and z=0/NZ-1
                    if (ny < 0 || ny >= NY || nz < 0 || nz >= NZ) {
                        // Bounce back normal component, preserve tangential velocity
                        int reflQ = q;
                        if (ny < 0 || ny >= NY) {
                            // Reflect Y component
                            for (int r = 1; r < Q; r++) {
                                if (cast(int)CX[r] == cx && cast(int)CY[r] == -cy && cast(int)CZ[r] == cz) {
                                    reflQ = r;
                                    break;
                                }
                            }
                        } else {
                            // Reflect Z component
                            for (int r = 1; r < Q; r++) {
                                if (cast(int)CX[r] == cx && cast(int)CY[r] == cy && cast(int)CZ[r] == -cz) {
                                    reflQ = r;
                                    break;
                                }
                            }
                        }
                        (*dst)[reflQ][idx] = (*src)[q][idx];
                        continue;
                    }

                    // Stream outside inlet/outlet handled by dedicated BC pass
                    if (nx < 0 || nx >= NX) {
                        continue;
                    }

                    int nIdx = (nz * NY + ny) * NX + nx;
                    int nTag = cast(int)g.cellType[nIdx];
                    if (nTag < 0) {
                        // Half-way bounce-back on immersed solid bluff body:
                        // Momentum transferred to solid is 2 * f_q(x_f) * c_q
                        float fOut = (*src)[q][idx];
                        (*dst)[oppQ][idx] = fOut;
                        float twoF = 2.0f * fOut;
                        fx += twoF * cast(float)cx;
                        fy += twoF * cast(float)cy;
                        fz += twoF * cast(float)cz;
                        links++;
                    } else {
                        (*dst)[q][nIdx] = (*src)[q][idx];
                    }
                }
            }
        }
    }

    g.activeBuf ^= 1;
    forces.dragX = fx;
    forces.liftY = fy;
    forces.sideZ = fz;
    forces.boundaryLinks = links;
}

// Apply Zou-He / regularized equilibrium velocity inlet at x = 0 and convective outlet at x = NX-1
void applyWindTunnelBC(LbmGrid* g, float uInlet, int step) {
    auto fBuf = (g.activeBuf == 0) ? &g.fA : &g.fB;

    // Small deterministic asymmetric cross-stream trigger in first 10 steps to initiate 3D Karman vortex shedding
    float asym = (step < 10) ? (0.004f * uInlet) : 0.0f;

    for (int z = 0; z < NZ; z++) {
        float zNorm = (cast(float)z - 0.5f * cast(float)(NZ - 1)) / (0.5f * cast(float)NZ);
        for (int y = 0; y < NY; y++) {
            float yNorm = (cast(float)y - 0.5f * cast(float)(NY - 1)) / (0.5f * cast(float)NY);

            // 1. Inlet x = 0: Regularized Zou-He prescribed velocity with slight boundary-layer taper
            int inIdx = cellIdx(0, y, z);
            if (cast(int)g.cellType[inIdx] >= 0) {
                float wallTaper = 1.0f - 0.08f * (yNorm * yNorm * yNorm * yNorm + zNorm * zNorm * zNorm * zNorm);
                float ux0 = uInlet * wallTaper;
                float uy0 = asym * zNorm;
                float uz0 = -asym * yNorm;

                // Estimate inlet density from known interior + transverse populations:
                // rho = (f0 + f3+f4+f5+f6 + f15+f16+f17+f18 + 2*(f2 + f8+f10+f12+f14)) / (1 - ux0)
                float fMid = (*fBuf)[0][inIdx]
                           + (*fBuf)[3][inIdx] + (*fBuf)[4][inIdx] + (*fBuf)[5][inIdx] + (*fBuf)[6][inIdx]
                           + (*fBuf)[15][inIdx] + (*fBuf)[16][inIdx] + (*fBuf)[17][inIdx] + (*fBuf)[18][inIdx];
                float fBack = (*fBuf)[2][inIdx] + (*fBuf)[8][inIdx] + (*fBuf)[10][inIdx]
                            + (*fBuf)[12][inIdx] + (*fBuf)[14][inIdx];
                float rhoIn = (fMid + 2.0f * fBack) / (1.0f - ux0);
                if (rhoIn < 0.85f) rhoIn = 0.85f;
                if (rhoIn > 1.15f) rhoIn = 1.15f;

                // Non-equilibrium bounce-back for unknown incoming links (+x: 1, 7, 9, 11, 13)
                immutable ubyte[5] inLinks = [1, 7, 9, 11, 13];
                for (int k = 0; k < 5; k++) {
                    int q = inLinks[k];
                    int oq = OPP[q];
                    float eqQ  = feqScalar(q,  rhoIn, ux0, uy0, uz0);
                    float eqOq = feqScalar(oq, rhoIn, ux0, uy0, uz0);
                    (*fBuf)[q][inIdx] = eqQ + ((*fBuf)[oq][inIdx] - eqOq);
                }
            }

            // 2. Outlet x = NX - 1: Convective / zero-gradient pressure outlet (rho = 1.0)
            int outIdx = cellIdx(NX - 1, y, z);
            int prevIdx = cellIdx(NX - 2, y, z);
            if (cast(int)g.cellType[outIdx] >= 0 && cast(int)g.cellType[prevIdx] >= 0) {
                float uxP = g.ux[prevIdx];
                float uyP = g.uy[prevIdx];
                float uzP = g.uz[prevIdx];
                if (uxP < 0.0f) uxP = 0.0f; // prevent backflow instability

                immutable ubyte[5] outLinks = [2, 8, 10, 12, 14];
                for (int k = 0; k < 5; k++) {
                    int q = outLinks[k];
                    float fEq = feqScalar(q, 1.0f, uxP, uyP, uzP);
                    float fNeqPrev = (*fBuf)[q][prevIdx] - feqScalar(q, g.rho[prevIdx], uxP, uyP, uzP);
                    (*fBuf)[q][outIdx] = fEq + 0.5f * fNeqPrev;
                }
            }
        }
    }
}
