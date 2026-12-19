module types;

enum int MAX_NODES = 64;
enum int MAX_ELEMS = 192;
enum int MAX_DOF = 192; // 3 DOFs per node (ux, uy, rz)
enum int MAX_NNZ = 6144;
enum int MAX_BAND = 16384;
enum int KRYLOV_M = 28;
enum int NUM_MODES = 8;

struct BeamElem {
    int n0;
    int n1;
    double ea;
    double ei;
    double rhoA;
}

struct SparseCSR {
    int n;
    int nnz;
    int[MAX_DOF + 1] rowPtr;
    int[MAX_NNZ] colIdx;
    double[MAX_NNZ] val;
}

struct SkylineSys {
    int n;
    int totalBand;
    int[MAX_DOF] colTop;
    int[MAX_DOF] colOff;
    double[MAX_DOF] diag;
    double[MAX_BAND] band;
}

struct LanczosWorkspace {
    int numNodes;
    int numElems;
    int numDof;

    double[MAX_NODES] nodeX;
    double[MAX_NODES] nodeY;
    ubyte[MAX_NODES] fixedMask; // bit 0: ux, bit 1: uy, bit 2: rz
    double[MAX_DOF] lumpMass;
    int[MAX_DOF] dofMap; // global node*3+c -> free DOF index (-1 if fixed)

    BeamElem[MAX_ELEMS] elems;

    SparseCSR K;
    SparseCSR M;
    SkylineSys A; // Shifted K - sigma * M factored as L D L^T

    // Dense 1D assembly accumulator for symmetric CSR extraction
    double[MAX_DOF * MAX_DOF] tmpK;
    double[MAX_DOF * MAX_DOF] tmpM;

    // Lanczos Krylov basis Q[m][n] and tridiagonal T_m
    align(16) double[KRYLOV_M][MAX_DOF] Q;
    align(16) double[MAX_DOF] w;
    align(16) double[MAX_DOF] Mv;
    align(16) double[MAX_DOF] Kv;
    align(16) double[MAX_DOF] rhs;
    align(16) double[MAX_DOF] scratch;

    double[KRYLOV_M] alpha;
    double[KRYLOV_M] beta;
    double[KRYLOV_M] triDiag;
    double[KRYLOV_M] triSub;
    double[KRYLOV_M * KRYLOV_M] ritzVecs;

    double[NUM_MODES] eigvals;
    double[NUM_MODES] freqsHz;
    double[NUM_MODES] residuals;
    double[NUM_MODES][MAX_DOF] modes;
}

__gshared LanczosWorkspace g_ws;
