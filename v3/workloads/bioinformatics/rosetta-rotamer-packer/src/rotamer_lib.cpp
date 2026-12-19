#include "packer_types.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static constexpr float PI_F = 3.14159265358979323846f;
static constexpr float DEG2RAD_F = PI_F / 180.0f;

static inline Vec3f vadd(Vec3f a, Vec3f b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3f vsub(Vec3f a, Vec3f b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3f vmul(Vec3f a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float vdot(Vec3f a, Vec3f b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3f vcross(Vec3f a, Vec3f b) {
    return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}
static inline Vec3f vnorm(Vec3f a) {
    float n = sqrtf(vdot(a, a));
    if (n < 1e-6f) return {1.0f, 0.0f, 0.0f};
    return vmul(a, 1.0f / n);
}

static Vec3f nerf(Vec3f a, Vec3f b, Vec3f c, float len, float theta_rad, float torsion_rad) {
    Vec3f bc = vnorm(vsub(c, b));
    Vec3f n = vnorm(vcross(vsub(b, a), bc));
    Vec3f m = vcross(n, bc);
    float st = sinf(theta_rad), ct = cosf(theta_rad);
    float sp = sinf(torsion_rad), cp = cosf(torsion_rad);
    return vadd(c, vadd(vmul(bc, -ct * len), vadd(vmul(m, st * cp * len), vmul(n, st * sp * len))));
}

struct AtomTemplate {
    float bond_len;
    float angle_deg;
    float radius;
    float eps;
    float charge;
    float lk_dg;
    float lk_lam;
};

static void set_atom(Rotamer &rot, uint8_t idx, Vec3f p,
                     float r, float eps, float q, float dg, float lam) {
    rot.ax[idx] = p.x;
    rot.ay[idx] = p.y;
    rot.az[idx] = p.z;
    rot.radius[idx] = r;
    rot.eps[idx] = eps;
    rot.charge[idx] = q;
    rot.lk_dgfree[idx] = dg;
    rot.lk_lambda[idx] = lam;
}

static void build_sidechain_atoms(const BackboneRes &bb, Rotamer &rot, float chi1, float chi2) {
    // Pad unused SIMD lanes to neutral far coordinates so 4-lane loads are safe
    for (int k = 0; k < 12; k++) {
        rot.ax[k] = 1e4f;
        rot.ay[k] = 1e4f;
        rot.az[k] = 1e4f;
        rot.radius[k] = 1.5f;
        rot.eps[k] = 0.0f;
        rot.charge[k] = 0.0f;
        rot.lk_dgfree[k] = 0.0f;
        rot.lk_lambda[k] = 3.5f;
    }

    float c1 = chi1 * DEG2RAD_F;
    float c2 = chi2 * DEG2RAD_F;
    float tet = 109.5f * DEG2RAD_F;
    float sp2 = 120.0f * DEG2RAD_F;

    Vec3f cb = bb.cb;
    // Atom 0: CB (hydrophobic CH/CH2)
    set_atom(rot, 0, cb, 2.00f, 0.14f, 0.0f, 1.5f, 3.5f);

    Vec3f cg = nerf(bb.n, bb.ca, cb, 1.53f, tet, c1);
    uint8_t cnt = 1;

    switch (bb.aa) {
        case AA_VAL: {
            Vec3f cg2 = nerf(bb.n, bb.ca, cb, 1.53f, tet, c1 + 120.0f * DEG2RAD_F);
            set_atom(rot, 1, cg,  2.05f, 0.16f, 0.0f, 1.8f, 3.5f);
            set_atom(rot, 2, cg2, 2.05f, 0.16f, 0.0f, 1.8f, 3.5f);
            cnt = 3;
            break;
        }
        case AA_LEU: {
            set_atom(rot, 1, cg, 2.00f, 0.14f, 0.0f, 1.2f, 3.5f);
            Vec3f cd1 = nerf(bb.ca, cb, cg, 1.53f, tet, c2);
            Vec3f cd2 = nerf(bb.ca, cb, cg, 1.53f, tet, c2 + 120.0f * DEG2RAD_F);
            set_atom(rot, 2, cd1, 2.05f, 0.17f, 0.0f, 1.9f, 3.5f);
            set_atom(rot, 3, cd2, 2.05f, 0.17f, 0.0f, 1.9f, 3.5f);
            cnt = 4;
            break;
        }
        case AA_ILE: {
            Vec3f cg2 = nerf(bb.n, bb.ca, cb, 1.53f, tet, c1 - 120.0f * DEG2RAD_F);
            Vec3f cd1 = nerf(bb.ca, cb, cg, 1.53f, tet, c2);
            set_atom(rot, 1, cg,  2.00f, 0.15f, 0.0f, 1.4f, 3.5f);
            set_atom(rot, 2, cg2, 2.05f, 0.17f, 0.0f, 1.8f, 3.5f);
            set_atom(rot, 3, cd1, 2.05f, 0.17f, 0.0f, 1.9f, 3.5f);
            cnt = 4;
            break;
        }
        case AA_PHE:
        case AA_TYR: {
            set_atom(rot, 1, cg, 1.95f, 0.15f, 0.0f, 0.6f, 3.5f);
            Vec3f cd1 = nerf(bb.ca, cb, cg, 1.39f, sp2, c2);
            Vec3f cd2 = nerf(bb.ca, cb, cg, 1.39f, sp2, c2 + PI_F);
            Vec3f ce1 = nerf(cb, cg, cd1, 1.39f, sp2, PI_F);
            Vec3f ce2 = nerf(cb, cg, cd2, 1.39f, sp2, PI_F);
            Vec3f cz  = nerf(cg, cd1, ce1, 1.39f, sp2, 0.0f);
            set_atom(rot, 2, cd1, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 3, cd2, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 4, ce1, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 5, ce2, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 6, cz,  1.95f, 0.15f,  0.05f, 0.5f, 3.5f);
            cnt = 7;
            if (bb.aa == AA_TYR) {
                Vec3f oh = nerf(cd1, ce1, cz, 1.37f, sp2, PI_F);
                set_atom(rot, 7, oh, 1.55f, 0.16f, -0.35f, -4.5f, 3.5f);
                cnt = 8;
            }
            break;
        }
        case AA_TRP: {
            set_atom(rot, 1, cg, 1.95f, 0.15f, 0.0f, 0.5f, 3.5f);
            Vec3f cd1 = nerf(bb.ca, cb, cg, 1.37f, sp2, c2);
            Vec3f cd2 = nerf(bb.ca, cb, cg, 1.43f, sp2, c2 + PI_F);
            Vec3f ne1 = nerf(cb, cg, cd1, 1.38f, 108.0f * DEG2RAD_F, PI_F);
            Vec3f ce2 = nerf(cb, cg, cd2, 1.41f, 108.0f * DEG2RAD_F, PI_F);
            Vec3f ce3 = nerf(cb, cg, cd2, 1.40f, sp2, 0.0f);
            Vec3f cz2 = nerf(cg, cd2, ce2, 1.40f, sp2, PI_F);
            Vec3f cz3 = nerf(cg, cd2, ce3, 1.39f, sp2, PI_F);
            Vec3f ch2 = nerf(cd2, ce2, cz2, 1.39f, sp2, 0.0f);
            set_atom(rot, 2, cd1, 1.95f, 0.15f, -0.05f, 0.4f, 3.5f);
            set_atom(rot, 3, cd2, 1.95f, 0.15f,  0.00f, 0.5f, 3.5f);
            set_atom(rot, 4, ne1, 1.65f, 0.16f, -0.25f, -3.2f, 3.5f);
            set_atom(rot, 5, ce2, 1.95f, 0.15f,  0.05f, 0.4f, 3.5f);
            set_atom(rot, 6, ce3, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 7, cz2, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 8, cz3, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            set_atom(rot, 9, ch2, 1.95f, 0.15f, -0.05f, 0.5f, 3.5f);
            cnt = 10;
            break;
        }
        case AA_MET: {
            set_atom(rot, 1, cg, 2.00f, 0.14f, 0.0f, 1.1f, 3.5f);
            Vec3f sd = nerf(bb.ca, cb, cg, 1.81f, tet, c2);
            Vec3f ce = nerf(cb, cg, sd, 1.79f, 100.0f * DEG2RAD_F, c2 * 0.5f);
            set_atom(rot, 2, sd, 1.90f, 0.22f, -0.10f, -0.6f, 3.5f);
            set_atom(rot, 3, ce, 2.05f, 0.16f,  0.05f,  1.6f, 3.5f);
            cnt = 4;
            break;
        }
        case AA_SER: {
            Vec3f og = nerf(bb.n, bb.ca, cb, 1.42f, tet, c1);
            set_atom(rot, 1, og, 1.55f, 0.16f, -0.35f, -4.8f, 3.5f);
            cnt = 2;
            break;
        }
        case AA_ASP: {
            set_atom(rot, 1, cg, 1.85f, 0.12f, 0.30f, -0.5f, 3.5f);
            Vec3f od1 = nerf(bb.ca, cb, cg, 1.25f, sp2, c2);
            Vec3f od2 = nerf(bb.ca, cb, cg, 1.25f, sp2, c2 + PI_F);
            set_atom(rot, 2, od1, 1.52f, 0.16f, -0.65f, -7.8f, 6.0f);
            set_atom(rot, 3, od2, 1.52f, 0.16f, -0.65f, -7.8f, 6.0f);
            cnt = 4;
            break;
        }
        case AA_GLU: {
            set_atom(rot, 1, cg, 2.00f, 0.14f, 0.0f, 0.8f, 3.5f);
            Vec3f cd  = nerf(bb.ca, cb, cg, 1.52f, tet, c2);
            Vec3f oe1 = nerf(cb, cg, cd, 1.25f, sp2, c1 * 0.5f);
            Vec3f oe2 = nerf(cb, cg, cd, 1.25f, sp2, c1 * 0.5f + PI_F);
            set_atom(rot, 2, cd,  1.85f, 0.12f,  0.30f, -0.5f, 3.5f);
            set_atom(rot, 3, oe1, 1.52f, 0.16f, -0.65f, -7.8f, 6.0f);
            set_atom(rot, 4, oe2, 1.52f, 0.16f, -0.65f, -7.8f, 6.0f);
            cnt = 5;
            break;
        }
        case AA_LYS: {
            set_atom(rot, 1, cg, 2.00f, 0.14f, 0.0f, 0.8f, 3.5f);
            Vec3f cd = nerf(bb.ca, cb, cg, 1.52f, tet, c2);
            Vec3f ce = nerf(bb.ca, cg, cd, 1.52f, tet, 180.0f * DEG2RAD_F);
            Vec3f nz = nerf(cg, cd, ce, 1.49f, tet, c1);
            set_atom(rot, 2, cd, 2.00f, 0.14f, 0.00f,  0.6f, 3.5f);
            set_atom(rot, 3, ce, 2.00f, 0.14f, 0.25f, -0.5f, 3.5f);
            set_atom(rot, 4, nz, 1.65f, 0.16f, 0.75f, -9.2f, 6.0f);
            cnt = 5;
            break;
        }
        default: { // AA_HIS
            set_atom(rot, 1, cg, 1.95f, 0.15f, 0.05f, 0.2f, 3.5f);
            Vec3f nd1 = nerf(bb.ca, cb, cg, 1.38f, 126.0f * DEG2RAD_F, c2);
            Vec3f cd2 = nerf(bb.ca, cb, cg, 1.36f, 126.0f * DEG2RAD_F, c2 + PI_F);
            Vec3f ce1 = nerf(cb, cg, nd1, 1.32f, 108.0f * DEG2RAD_F, PI_F);
            Vec3f ne2 = nerf(cb, cg, cd2, 1.37f, 108.0f * DEG2RAD_F, PI_F);
            set_atom(rot, 2, nd1, 1.65f, 0.16f, -0.25f, -4.0f, 3.5f);
            set_atom(rot, 3, cd2, 1.95f, 0.15f,  0.05f,  0.2f, 3.5f);
            set_atom(rot, 4, ce1, 1.95f, 0.15f,  0.15f,  0.1f, 3.5f);
            set_atom(rot, 5, ne2, 1.65f, 0.16f, -0.25f, -4.0f, 3.5f);
            cnt = 6;
            break;
        }
    }
    rot.n_atoms = cnt;
}

void build_scaffold_and_rotamers(PackerProblem &prob, uint64_t seed) {
    uint64_t rng = seed;
    prob.bb = (BackboneRes *)glorp_calloc(NUM_POSITIONS, sizeof(BackboneRes));
    prob.rotamers = (Rotamer *)glorp_calloc(NUM_POSITIONS * MAX_ROTAMERS, sizeof(Rotamer));
    prob.e1 = (float *)glorp_calloc(NUM_POSITIONS * MAX_ROTAMERS, sizeof(float));

    // Construct a compact 4-helix-bundle / coiled-coil hydrophobic core + salt-bridge interface
    // Helices of 9 residues packed around a central axis with ~9.8 A inter-helix spacing
    const AminoAcid seq_pattern[12] = {
        AA_LEU, AA_ASP, AA_PHE, AA_VAL, AA_LYS, AA_ILE,
        AA_TRP, AA_SER, AA_GLU, AA_MET, AA_HIS, AA_TYR
    };

    for (uint32_t h = 0; h < 4; h++) {
        float hx = (h == 0 || h == 3) ? -4.7f : 4.7f;
        float hy = (h < 2) ? -4.7f : 4.7f;
        float dir = (h % 2 == 0) ? 1.0f : -1.0f;

        Vec3f prev_n = {hx, hy, (dir > 0 ? 0.0f : 15.0f)};
        Vec3f prev_ca = {hx + 1.45f, hy, prev_n.z};
        Vec3f prev_c = {hx + 2.0f, hy + 1.4f, prev_n.z};

        for (uint32_t k = 0; k < 11; k++) {
            uint32_t pos = h * 11u + k;
            BackboneRes &b = prob.bb[pos];
            // Helix interior vs turn
            bool is_helix = (k < 9);
            float jitter = (float)((int32_t)(glorp_splitmix64(&rng) % 200u) - 100) * 0.03f;
            b.phi = (is_helix ? -58.0f : -95.0f) + jitter;
            b.psi = (is_helix ? -46.0f : 125.0f) + jitter;

            if (k == 0) {
                b.n = prev_n;
                b.ca = prev_ca;
                b.c = prev_c;
            } else {
                const BackboneRes &p = prob.bb[pos - 1];
                b.n  = nerf(p.n, p.ca, p.c, 1.33f, 116.2f * DEG2RAD_F, p.psi * DEG2RAD_F);
                b.ca = nerf(p.ca, p.c, b.n, 1.46f, 121.7f * DEG2RAD_F, 180.0f * DEG2RAD_F);
                b.c  = nerf(p.c, b.n, b.ca, 1.52f, 111.2f * DEG2RAD_F, b.phi * DEG2RAD_F);
            }
            b.o = nerf(b.n, b.ca, b.c, 1.23f, 120.8f * DEG2RAD_F, (b.psi + 180.0f) * DEG2RAD_F);
            // Place L-amino acid CB atom in tetrahedral orientation relative to N, CA, C
            b.cb = nerf(b.n, b.c, b.ca, 1.53f, 110.5f * DEG2RAD_F, -122.0f * DEG2RAD_F);

            // Bias inward-facing core positions to hydrophobic/aromatic, outer to polar/charged
            Vec3f ca_to_cb = vsub(b.cb, b.ca);
            Vec3f to_center = {-b.ca.x, -b.ca.y, 0.0f};
            bool inward = vdot(ca_to_cb, to_center) > 0.0f;
            if (inward) {
                const AminoAcid core_aa[6] = {AA_VAL, AA_LEU, AA_ILE, AA_PHE, AA_MET, AA_TRP};
                b.aa = core_aa[(pos + (uint32_t)glorp_splitmix64(&rng)) % 6u];
            } else {
                b.aa = seq_pattern[(pos * 5u + h) % 12u];
            }

            // Generate backbone-dependent rotamer chi1 x chi2 grid
            const float chi1_grid[3] = {-60.0f, 180.0f, 60.0f};
            const float chi2_grid[6] = {-60.0f, 180.0f, 60.0f, -90.0f, 90.0f, 0.0f};
            uint8_t n_c1 = 3;
            uint8_t n_c2 = (b.aa == AA_VAL || b.aa == AA_SER) ? 2 : 5;
            uint8_t r_cnt = 0;

            for (uint8_t i1 = 0; i1 < n_c1 && r_cnt < MAX_ROTAMERS; i1++) {
                for (uint8_t i2 = 0; i2 < n_c2 && r_cnt < MAX_ROTAMERS; i2++) {
                    Rotamer &rot = prob.rotamers[pos * MAX_ROTAMERS + r_cnt];
                    float c1 = chi1_grid[i1] + (float)((int32_t)(glorp_splitmix64(&rng) % 11u) - 5);
                    float c2 = chi2_grid[i2] + (float)((int32_t)(glorp_splitmix64(&rng) % 11u) - 5);
                    rot.chi1_deg = c1;
                    rot.chi2_deg = c2;
                    // Dunbrack internal preference: g- (-60) and trans (180) favored in alpha-helix
                    float p_c1 = (i1 == 0) ? 0.45f : (i1 == 1) ? 0.85f : 2.10f;
                    float p_c2 = (i2 <= 1) ? 0.30f : 1.15f;
                    rot.e_dunbrack = p_c1 + p_c2 + 0.05f * fabsf(b.phi + 60.0f) * 0.02f;
                    rot.alive = true;
                    build_sidechain_atoms(b, rot, c1, c2);
                    r_cnt++;
                }
            }
            b.num_rotamers = r_cnt;
        }
    }
}
