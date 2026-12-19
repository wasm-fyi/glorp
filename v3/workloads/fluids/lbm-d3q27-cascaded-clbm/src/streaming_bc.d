module streaming_bc;

import d3q27;

nothrow @nogc:

/// Pull-streaming across the 27 SoA planes with periodic spanwise/vertical walls,
/// halfway bounce-back on the immersed bluff body (recording MEM aerodynamic drag/lift),
/// and regularized inlet/outlet boundaries.
void streamAndApplyBC(ref double[NCELLS][Q] fSrc, ref double[NCELLS][Q] fDst) {
    double fxAcc = 0.0;
    double fyAcc = 0.0;
    double fzAcc = 0.0;

    for (size_t z = 0; z < NZ; z++) {
        for (size_t y = 0; y < NY; y++) {
            for (size_t x = 0; x < NX; x++) {
                const size_t idx = cellIndex(x, y, z);
                const ubyte ctype = cellType[idx];
                if (ctype == CELL_SOLID) continue;

                for (size_t q = 0; q < Q; q++) {
                    const int dx = CX[q];
                    const int dy = CY[q];
                    const int dz = CZ[q];

                    // Source coordinate (x - dx, y - dy, z - dz)
                    const int sx_i = cast(int)x - dx;
                    const size_t sy = cast(size_t)((cast(int)y - dy + cast(int)NY) % cast(int)NY);
                    const size_t sz = cast(size_t)((cast(int)z - dz + cast(int)NZ) % cast(int)NZ);

                    // Out-of-bounds in X handled by inlet/outlet BC after streaming
                    if (sx_i < 0 || sx_i >= cast(int)NX) {
                        fDst[q][idx] = fSrc[q][idx];
                        continue;
                    }

                    const size_t sx = cast(size_t)sx_i;
                    const size_t sIdx = cellIndex(sx, sy, sz);

                    if (cellType[sIdx] == CELL_SOLID) {
                        // Halfway bounce-back from solid obstacle + Momentum Exchange Method (MEM)
                        const size_t qOpp = oppositeDir(q);
                        const double fOut = fSrc[qOpp][idx];
                        fDst[q][idx] = fOut;
                        // Momentum transferred to solid is 2 * c_{qOpp} * fOut = -2 * c_q * fOut
                        const double mom = -2.0 * fOut;
                        fxAcc += mom * cast(double)dx;
                        fyAcc += mom * cast(double)dy;
                        fzAcc += mom * cast(double)dz;
                    } else {
                        fDst[q][idx] = fSrc[q][sIdx];
                    }
                }
            }
        }
    }

    memForceX = fxAcc;
    memForceY = fyAcc;
    memForceZ = fzAcc;

    // Regularized velocity inlet at x = 0 and zero-gradient convective outlet at x = NX - 1
    double[Q] feq = void;
    for (size_t z = 0; z < NZ; z++) {
        const double zNorm = (cast(double)z - 0.5 * cast(double)(NZ - 1)) / (0.5 * cast(double)NZ);
        for (size_t y = 0; y < NY; y++) {
            const double yNorm = (cast(double)y - 0.5 * cast(double)(NY - 1)) / (0.5 * cast(double)NY);

            // Inlet (x = 0): smooth weakly sheared jet profile
            const size_t idxIn = cellIndex(0, y, z);
            if (cellType[idxIn] != CELL_SOLID) {
                const double uxIn = U_INLET * (1.0 - 0.12 * (yNorm * yNorm + zNorm * zNorm));
                const double uyIn = 0.008 * U_INLET * zNorm;
                const double uzIn = -0.008 * U_INLET * yNorm;
                const double rhoIn = 1.0;
                computeEquilibrium(rhoIn, uxIn, uyIn, uzIn, feq.ptr);
                // Blend incoming populations with regularized equilibrium from neighbor cell x=1
                const size_t idxIn1 = cellIndex(1, y, z);
                for (size_t q = 0; q < Q; q++) {
                    if (CX[q] > 0) {
                        fDst[q][idxIn] = feq[q];
                    } else if (CX[q] == 0) {
                        fDst[q][idxIn] = 0.5 * (fDst[q][idxIn] + feq[q]);
                    } else {
                        fDst[q][idxIn] = 0.7 * fDst[q][idxIn] + 0.3 * fDst[q][idxIn1];
                    }
                }
            }

            // Outlet (x = NX - 1): zero-gradient outflow with pressure anchor rho = 1.0
            const size_t idxOut = cellIndex(NX - 1, y, z);
            const size_t idxOut1 = cellIndex(NX - 2, y, z);
            if (cellType[idxOut] != CELL_SOLID && cellType[idxOut1] != CELL_SOLID) {
                for (size_t q = 0; q < Q; q++) {
                    if (CX[q] < 0) {
                        fDst[q][idxOut] = fDst[q][idxOut1];
                    }
                }
            }
        }
    }
}
