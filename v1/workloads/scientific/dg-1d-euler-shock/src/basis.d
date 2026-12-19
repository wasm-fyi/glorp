module basis;

@nogc nothrow:

// Maximum polynomial degree P3 => 4 modal Legendre coefficients per variable.
enum int MAX_MODES = 4;
enum int NQUAD = 5;   // 5-point Gauss-Legendre quadrature (exact to deg 9)
enum int NGL = 4;     // 4-point Gauss-Lobatto nodes for positivity limiting

// 5-point Gauss-Legendre nodes on [-1, 1]
immutable double[NQUAD] GL_NODES = [
    -0.90617984593866399280,
    -0.53846931010568309104,
     0.0,
     0.53846931010568309104,
     0.90617984593866399280
];

// 5-point Gauss-Legendre weights on [-1, 1] (sum = 2)
immutable double[NQUAD] GL_WEIGHTS = [
    0.23692688505618908751,
    0.47862867049936646804,
    0.56888888888888888889,
    0.47862867049936646804,
    0.23692688505618908751
];

// 4-point Gauss-Lobatto nodes on [-1, 1]: -1, -1/sqrt(5), +1/sqrt(5), +1
immutable double[NGL] LOBATTO_NODES = [
    -1.0,
    -0.44721359549995793928,
     0.44721359549995793928,
     1.0
];

// Inverse of diagonal Legendre mass matrix M_k = 2 / (2k + 1)
// Note: in physical coordinates of width dx, M_phys = dx / (2k + 1),
// so M_phys^-1 = (2k + 1) / dx.
immutable double[MAX_MODES] INV_MASS_REF = [
    0.5, // (2*0 + 1) / 2
    1.5, // (2*1 + 1) / 2
    2.5, // (2*2 + 1) / 2
    3.5  // (2*3 + 1) / 2
];

immutable double[MAX_MODES] LEGENDRE_SCALE = [
    1.0, // 2*0 + 1
    3.0, // 2*1 + 1
    5.0, // 2*2 + 1
    7.0  // 2*3 + 1
];

// P_k(-1) = (-1)^k, P_k(+1) = +1
immutable double[MAX_MODES] PHI_LEFT = [ 1.0, -1.0, 1.0, -1.0 ];
immutable double[MAX_MODES] PHI_RIGHT = [ 1.0,  1.0, 1.0,  1.0 ];

double legendreP(int k, double xi) pure @safe {
    switch (k) {
        case 0: return 1.0;
        case 1: return xi;
        case 2: return 0.5 * (3.0 * xi * xi - 1.0);
        case 3: return 0.5 * xi * (5.0 * xi * xi - 3.0);
        default: return 0.0;
    }
}

double legendreDP(int k, double xi) pure @safe {
    switch (k) {
        case 0: return 0.0;
        case 1: return 1.0;
        case 2: return 3.0 * xi;
        case 3: return 0.5 * (15.0 * xi * xi - 3.0);
        default: return 0.0;
    }
}

struct BasisTables {
    double[MAX_MODES][NQUAD] phiQ;       // P_k(xi_q)
    double[MAX_MODES][NQUAD] dphiQ;      // P_k'(xi_q)
    double[MAX_MODES][NQUAD] wDphiQ;     // w_q * P_k'(xi_q)
    double[MAX_MODES][NQUAD] projW;      // (2k+1)/2 * w_q * P_k(xi_q)
    double[MAX_MODES][NGL] phiLobatto;   // P_k(xi_lobatto_q)
}

void initBasisTables(ref BasisTables tbl) pure @safe {
    for (int q = 0; q < NQUAD; q++) {
        double xi = GL_NODES[q];
        double w = GL_WEIGHTS[q];
        for (int k = 0; k < MAX_MODES; k++) {
            double p = legendreP(k, xi);
            double dp = legendreDP(k, xi);
            tbl.phiQ[q][k] = p;
            tbl.dphiQ[q][k] = dp;
            tbl.wDphiQ[q][k] = w * dp;
            tbl.projW[q][k] = INV_MASS_REF[k] * w * p;
        }
    }
    for (int q = 0; q < NGL; q++) {
        double xi = LOBATTO_NODES[q];
        for (int k = 0; k < MAX_MODES; k++) {
            tbl.phiLobatto[q][k] = legendreP(k, xi);
        }
    }
}
