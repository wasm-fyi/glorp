module backbone;

import vec3;

extern (C) @nogc nothrow {
    void* glorp_calloc(size_t nmemb, size_t size);
    void* glorp_malloc(size_t size);
}

enum double DEG2RAD = 3.14159265358979323846 / 180.0;

struct Residue {
    Vec3 n;
    Vec3 ca;
    Vec3 c;
    Vec3 o;
    Vec3 h;
    byte isProline;
    byte ssTrue3; // 'H', 'E', 'C'
    byte ssDssp8; // 'H','G','I','E','B','T','S','C'
    byte ssDssp3; // 'H','E','C'
    double phi;
    double psi;
    double minDonorE;
    double minAcceptorE;
}

struct ProteinChain {
    Residue* res;
    int length;
}

@nogc nothrow:

private uint splitmix32(ref ulong state) {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return cast(uint)((z ^ (z >> 31)) >> 32);
}

private double randSym(ref ulong state) {
    uint r = splitmix32(state);
    return (cast(double)r / 4294967295.0) * 2.0 - 1.0;
}

/// Build a synthetic multi-domain protein chain using NeRF kinematics with
/// realistic alpha-helices, 3_10-helices, parallel/antiparallel beta-sheets,
/// and beta-turns, folded in 3D so non-local beta-strands pack into sheets.
ProteinChain buildProteinFold(int foldKind, ulong seed) {
    ulong rng = seed;
    int len = (foldKind == 0) ? 168 : 144;
    Residue* arr = cast(Residue*)glorp_calloc(cast(size_t)len, Residue.sizeof);

    double* phis = cast(double*)glorp_malloc(cast(size_t)len * double.sizeof);
    double* psis = cast(double*)glorp_malloc(cast(size_t)len * double.sizeof);

    if (foldKind == 0) {
        // Alpha/beta mixed Rossmann-like segments:
        // [0..22] alpha-helix, [22..28] turn/loop, [28..40] beta-strand 1,
        // [40..46] hairpin turn, [46..58] beta-strand 2 (antiparallel to 1!),
        // [58..66] 3_10 helix, [66..92] alpha-helix 2, [92..98] tight turn,
        // [98..112] beta-strand 3, [112..118] turn, [118..132] beta-strand 4,
        // [132..168] C-terminal alpha-helix + coil
        for (int i = 0; i < len; i++) {
            double phi = -65.0;
            double psi = 145.0;
            byte ss = 'C';

            if ((i >= 2 && i < 22) || (i >= 66 && i < 92) || (i >= 136 && i < 160)) {
                phi = -57.0 + randSym(rng) * 3.5;
                psi = -47.0 + randSym(rng) * 3.5;
                ss = 'H';
            } else if (i >= 58 && i < 65) {
                // 3_10 helix
                phi = -49.0 + randSym(rng) * 2.5;
                psi = -26.0 + randSym(rng) * 2.5;
                ss = 'H';
            } else if ((i >= 28 && i < 40) || (i >= 46 && i < 58) ||
                       (i >= 98 && i < 112) || (i >= 118 && i < 132)) {
                phi = -135.0 + randSym(rng) * 4.0;
                psi = 135.0 + randSym(rng) * 4.0;
                ss = 'E';
            } else if (i == 41 || i == 42 || i == 113 || i == 114) {
                // Type-I' / Type-I beta-hairpin reverse turn so strands align antiparallel!
                phi = (i % 2 == 1) ? 60.0 : 90.0;
                psi = (i % 2 == 1) ? 30.0 : 0.0;
                ss = 'C';
            } else {
                phi = -85.0 + randSym(rng) * 25.0;
                psi = 10.0 + randSym(rng) * 40.0;
                ss = 'C';
            }

            phis[i] = phi * DEG2RAD;
            psis[i] = psi * DEG2RAD;
            arr[i].ssTrue3 = ss;
            arr[i].isProline = ((i % 29 == 13) && ss == 'C') ? 1 : 0;
        }
    } else {
        // Beta-sandwich fold: 6 antiparallel beta-strands connected by tight hairpin turns
        for (int i = 0; i < len; i++) {
            int blk = i % 24;
            double phi;
            double psi;
            byte ss;
            if (blk >= 2 && blk < 19) {
                phi = -138.0 + randSym(rng) * 3.0;
                psi = 136.0 + randSym(rng) * 3.0;
                ss = 'E';
            } else if (blk == 20 || blk == 21) {
                // Reverse hairpin turn
                phi = (blk == 20) ? 58.0 : 88.0;
                psi = (blk == 20) ? 34.0 : -4.0;
                ss = 'C';
            } else {
                phi = -75.0 + randSym(rng) * 18.0;
                psi = 140.0 + randSym(rng) * 18.0;
                ss = 'C';
            }
            phis[i] = phi * DEG2RAD;
            psis[i] = psi * DEG2RAD;
            arr[i].ssTrue3 = ss;
            arr[i].isProline = (blk == 0) ? 1 : 0;
        }
    }

    // Standard Engh-Huber peptide backbone bond geometry
    const double dNCa = 1.458;
    const double dCaC = 1.525;
    const double dCN  = 1.329;
    const double dCO  = 1.231;

    const double aCNCA = 121.7 * DEG2RAD;
    const double aNCaC = 111.2 * DEG2RAD;
    const double aCaCN = 116.2 * DEG2RAD;
    const double aCaCO = 120.8 * DEG2RAD;
    const double omega = 180.0 * DEG2RAD;

    // Seed residue 0
    arr[0].n  = Vec3(0.0, 0.0, 0.0);
    arr[0].ca = Vec3(dNCa, 0.0, 0.0);
    arr[0].c  = Vec3(
        dNCa + dCaC * cos(3.14159265358979323846 - aNCaC),
        dCaC * sin(3.14159265358979323846 - aNCaC),
        0.0
    );
    arr[0].o = nerfPlace(arr[0].n, arr[0].ca, arr[0].c, dCO, aCaCO, psis[0] + 3.14159265358979323846);

    for (int i = 1; i < len; i++) {
        arr[i].n  = nerfPlace(arr[i - 1].n, arr[i - 1].ca, arr[i - 1].c, dCN, aCaCN, psis[i - 1]);
        arr[i].ca = nerfPlace(arr[i - 1].ca, arr[i - 1].c, arr[i].n, dNCa, aCNCA, omega);
        arr[i].c  = nerfPlace(arr[i - 1].c, arr[i].n, arr[i].ca, dCaC, aNCaC, phis[i]);
        arr[i].o  = nerfPlace(arr[i].n, arr[i].ca, arr[i].c, dCO, aCaCO, psis[i] + 3.14159265358979323846);

        // Kabsch-Sander virtual amide H: placed 1.00 A from N_i antiparallel to C_{i-1}=O_{i-1}
        Vec3 coVec = (arr[i - 1].c - arr[i - 1].o).normalized();
        arr[i].h = arr[i].n + coVec.scale(1.0);
    }

    // Recompute actual dihedral torsions from 3D coordinates
    for (int i = 0; i < len; i++) {
        arr[i].phi = (i > 0) ? dihedralAngle(arr[i - 1].c, arr[i].n, arr[i].ca, arr[i].c) : 0.0;
        arr[i].psi = (i + 1 < len) ? dihedralAngle(arr[i].n, arr[i].ca, arr[i].c, arr[i + 1].n) : 0.0;
    }

    return ProteinChain(arr, len);
}
