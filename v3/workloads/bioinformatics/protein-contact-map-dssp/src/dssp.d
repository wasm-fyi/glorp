module dssp;

import vec3;
import backbone;

extern (C) @nogc nothrow {
    void* glorp_calloc(size_t nmemb, size_t size);
    void* glorp_malloc(size_t size);
    double acos(double x);
}

// Kabsch-Sander electrostatic factor: q1*q2*332 = 0.42 * 0.20 * 332 = 27.888 kcal*A/mol
enum double KS_FACTOR = 27.888;
enum double HBOND_CUTOFF = -0.5;
enum double CA_HBOND_PREFILTER = 12.0;
enum double CA_CONTACT_CUTOFF = 8.0;

struct HBondPair {
    int donor;    // i (provides N-H)
    int acceptor; // j (provides C=O)
    double energy;
}

struct DsspSummary {
    int nRes;
    int nHelixH;
    int nStrandE;
    int nBridgeB;
    int nTurnT;
    int nBendS;
    int nCoilC;
    int nHBonds;
    int nContacts;
    int nParallelBridges;
    int nAntiparallelBridges;
    long hbondEnergyMilli;
    ulong contactMapHash;
}

@nogc nothrow:

/// Compute Kabsch-Sander H-bond energy between donor i (N_i, H_i) and acceptor j (C_j, O_j).
private double kabschSanderEnergy(ref const Residue don, ref const Residue acc) {
    double rON = dist(acc.o, don.n);
    double rCH = dist(acc.c, don.h);
    double rOH = dist(acc.o, don.h);
    double rCN = dist(acc.c, don.n);

    if (rON < 0.5 || rCH < 0.5 || rOH < 0.5 || rCN < 0.5) {
        return -9.9;
    }
    double e = KS_FACTOR * (1.0 / rON + 1.0 / rCH - 1.0 / rOH - 1.0 / rCN);
    if (e < -9.9) e = -9.9;
    return e;
}

/// Full Kabsch-Sander DSSP secondary structure assignment & Ca contact map builder.
DsspSummary analyzeProteinDssp(ref ProteinChain chain) {
    int n = chain.length;
    DsspSummary sum;
    sum.nRes = n;

    // Dense boolean H-bond matrix (n x n) and contact map
    ubyte* hbondMat = cast(ubyte*)glorp_calloc(cast(size_t)(n * n), 1);
    int* donBest1 = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    int* donBest2 = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    double* donE1 = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* donE2 = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);

    for (int i = 0; i < n; i++) {
        donBest1[i] = -1;
        donBest2[i] = -1;
        donE1[i] = 0.0;
        donE2[i] = 0.0;
        chain.res[i].minDonorE = 0.0;
        chain.res[i].minAcceptorE = 0.0;
    }

    // 1. Pairwise Ca contact map + Kabsch-Sander H-bond electrostatic matrix
    ulong cmapHash = 14695981039346656037UL;
    for (int i = 0; i < n; i++) {
        for (int j = 0; j < n; j++) {
            double dca = dist(chain.res[i].ca, chain.res[j].ca);
            if (j >= i + 4 && dca < CA_CONTACT_CUTOFF) {
                sum.nContacts++;
                int qd = cast(int)(dca * 100.0);
                cmapHash = (cmapHash ^ (cast(ulong)i * 1315423911UL ^ cast(ulong)j ^ cast(ulong)qd)) * 1099511628211UL;
            }

            if (i == 0 || chain.res[i].isProline != 0) continue;
            int diff = i - j;
            if (diff < 0) diff = -diff;
            if (diff < 2) continue;
            if (dca > CA_HBOND_PREFILTER) continue;

            double e = kabschSanderEnergy(chain.res[i], chain.res[j]);
            if (e < HBOND_CUTOFF) {
                if (e < donE1[i]) {
                    donE2[i] = donE1[i];
                    donBest2[i] = donBest1[i];
                    donE1[i] = e;
                    donBest1[i] = j;
                } else if (e < donE2[i]) {
                    donE2[i] = e;
                    donBest2[i] = j;
                }
                if (e < chain.res[j].minAcceptorE) {
                    chain.res[j].minAcceptorE = e;
                }
            }
        }
    }

    for (int i = 0; i < n; i++) {
        chain.res[i].minDonorE = donE1[i];
        if (donBest1[i] >= 0) {
            hbondMat[i * n + donBest1[i]] = 1;
            sum.nHBonds++;
            sum.hbondEnergyMilli += cast(long)(donE1[i] * 1000.0);
        }
        if (donBest2[i] >= 0) {
            hbondMat[i * n + donBest2[i]] = 1;
            sum.nHBonds++;
            sum.hbondEnergyMilli += cast(long)(donE2[i] * 1000.0);
        }
    }

    // 2. Detect n-turns (3, 4, 5) where donor(i+k) -> acceptor(i)
    ubyte* turn3 = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);
    ubyte* turn4 = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);
    ubyte* turn5 = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);
    ubyte* isTurn = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);

    for (int i = 0; i < n; i++) {
        if (i + 3 < n && hbondMat[(i + 3) * n + i] != 0) {
            turn3[i] = 1;
            for (int k = i + 1; k < i + 3; k++) isTurn[k] = 1;
        }
        if (i + 4 < n && hbondMat[(i + 4) * n + i] != 0) {
            turn4[i] = 1;
            for (int k = i + 1; k < i + 4; k++) isTurn[k] = 1;
        }
        if (i + 5 < n && hbondMat[(i + 5) * n + i] != 0) {
            turn5[i] = 1;
            for (int k = i + 1; k < i + 5; k++) isTurn[k] = 1;
        }
    }

    // Minimal helices: two consecutive k-turns
    byte* helixState = cast(byte*)glorp_calloc(cast(size_t)n, 1);
    for (int i = 1; i + 4 < n; i++) {
        if (turn4[i - 1] != 0 && turn4[i] != 0) {
            for (int k = i; k < i + 4; k++) helixState[k] = 'H';
        }
    }
    for (int i = 1; i + 3 < n; i++) {
        if (turn3[i - 1] != 0 && turn3[i] != 0) {
            for (int k = i; k < i + 3; k++) {
                if (helixState[k] == 0) helixState[k] = 'G';
            }
        }
    }
    for (int i = 1; i + 5 < n; i++) {
        if (turn5[i - 1] != 0 && turn5[i] != 0) {
            for (int k = i; k < i + 5; k++) {
                if (helixState[k] == 0) helixState[k] = 'I';
            }
        }
    }

    // 3. Detect Parallel & Antiparallel Beta-Bridges -> Beta-Ladders (E vs B)
    ubyte* bridgePar = cast(ubyte*)glorp_calloc(cast(size_t)(n * n), 1);
    ubyte* bridgeAnti = cast(ubyte*)glorp_calloc(cast(size_t)(n * n), 1);
    ubyte* hasBridge = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);
    ubyte* inLadder = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);

    for (int i = 1; i + 1 < n; i++) {
        for (int j = i + 3; j + 1 < n; j++) {
            bool par1 = (hbondMat[j * n + (i - 1)] != 0) && (hbondMat[(i + 1) * n + j] != 0);
            bool par2 = (hbondMat[i * n + (j - 1)] != 0) && (hbondMat[(j + 1) * n + i] != 0);
            if (par1 || par2) {
                bridgePar[i * n + j] = 1;
                bridgePar[j * n + i] = 1;
                hasBridge[i] = 1;
                hasBridge[j] = 1;
                sum.nParallelBridges++;
            }

            bool anti1 = (hbondMat[i * n + j] != 0) && (hbondMat[j * n + i] != 0);
            bool anti2 = (hbondMat[(i + 1) * n + (j - 1)] != 0) && (hbondMat[(j + 1) * n + (i - 1)] != 0);
            if (anti1 || anti2) {
                bridgeAnti[i * n + j] = 1;
                bridgeAnti[j * n + i] = 1;
                hasBridge[i] = 1;
                hasBridge[j] = 1;
                sum.nAntiparallelBridges++;
            }
        }
    }

    // Link bridges into ladders (allow standard DSSP bulge: di <= 2, dj <= 2)
    for (int i = 1; i + 1 < n; i++) {
        for (int j = 1; j + 1 < n; j++) {
            if (bridgePar[i * n + j] != 0) {
                for (int di = 1; di <= 2 && i + di < n; di++) {
                    for (int dj = 1; dj <= 2 && j + dj < n; dj++) {
                        if (bridgePar[(i + di) * n + (j + dj)] != 0) {
                            for (int a = i; a <= i + di; a++) inLadder[a] = 1;
                            for (int b = j; b <= j + dj; b++) inLadder[b] = 1;
                        }
                    }
                }
            }
            if (bridgeAnti[i * n + j] != 0) {
                for (int di = 1; di <= 2 && i + di < n; di++) {
                    for (int dj = 1; dj <= 2 && j - dj >= 0; dj++) {
                        if (bridgeAnti[(i + di) * n + (j - dj)] != 0) {
                            for (int a = i; a <= i + di; a++) inLadder[a] = 1;
                            for (int b = j - dj; b <= j; b++) inLadder[b] = 1;
                        }
                    }
                }
            }
        }
    }

    // 4. Bends (S): angle between (Ca[i]-Ca[i-2]) and (Ca[i+2]-Ca[i]) > 70 deg (cos < 0.34202)
    ubyte* isBend = cast(ubyte*)glorp_calloc(cast(size_t)n, 1);
    for (int i = 2; i + 2 < n; i++) {
        Vec3 v1 = (chain.res[i].ca - chain.res[i - 2].ca).normalized();
        Vec3 v2 = (chain.res[i + 2].ca - chain.res[i].ca).normalized();
        if (v1.dot(v2) < 0.3420201433) {
            isBend[i] = 1;
        }
    }

    // 5. Final DSSP 8-state & 3-state assignment (priority H > B > E > G > I > T > S > C)
    for (int i = 0; i < n; i++) {
        byte ss8 = 'C';
        if (helixState[i] == 'H') ss8 = 'H';
        else if (inLadder[i] != 0) ss8 = 'E';
        else if (hasBridge[i] != 0) ss8 = 'B';
        else if (helixState[i] == 'G') ss8 = 'G';
        else if (helixState[i] == 'I') ss8 = 'I';
        else if (isTurn[i] != 0) ss8 = 'T';
        else if (isBend[i] != 0) ss8 = 'S';

        chain.res[i].ssDssp8 = ss8;
        byte ss3 = 'C';
        if (ss8 == 'H' || ss8 == 'G' || ss8 == 'I') ss3 = 'H';
        else if (ss8 == 'E' || ss8 == 'B') ss3 = 'E';
        chain.res[i].ssDssp3 = ss3;

        if (ss8 == 'H' || ss8 == 'G' || ss8 == 'I') sum.nHelixH++;
        else if (ss8 == 'E') sum.nStrandE++;
        else if (ss8 == 'B') sum.nBridgeB++;
        else if (ss8 == 'T') sum.nTurnT++;
        else if (ss8 == 'S') sum.nBendS++;
        else sum.nCoilC++;
    }

    sum.contactMapHash = cmapHash;
    return sum;
}
