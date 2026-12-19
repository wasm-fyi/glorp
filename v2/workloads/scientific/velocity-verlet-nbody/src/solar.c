#include "nbody.h"
#include "glorp_shim.h"
#include <math.h>

void nbody_alloc(NBodySoA *s) {
    size_t bytes = (size_t)NBODY_COUNT * sizeof(double);
    s->px = (double *)glorp_malloc(bytes);
    s->py = (double *)glorp_malloc(bytes);
    s->pz = (double *)glorp_malloc(bytes);
    s->vx = (double *)glorp_malloc(bytes);
    s->vy = (double *)glorp_malloc(bytes);
    s->vz = (double *)glorp_malloc(bytes);
    s->ax = (double *)glorp_malloc(bytes);
    s->ay = (double *)glorp_malloc(bytes);
    s->az = (double *)glorp_malloc(bytes);
    s->mass = (double *)glorp_malloc(bytes);
}

static double rand_unit(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

void nbody_init_solar_system(NBodySoA *s) {
    // Central star (Sun)
    s->px[0] = 0.0; s->py[0] = 0.0; s->pz[0] = 0.0;
    s->vx[0] = 0.0; s->vy[0] = 0.0; s->vz[0] = 0.0;
    s->mass[0] = 1.0;

    // 8 major planets (semi-major axis AU, eccentricity, inclination rad, mass in M_sun)
    static const double planet_a[8] = {0.387, 0.723, 1.000, 1.524, 5.204, 9.582, 19.20, 30.05};
    static const double planet_e[8] = {0.205, 0.007, 0.017, 0.093, 0.049, 0.057, 0.046, 0.010};
    static const double planet_i[8] = {0.122, 0.059, 0.000, 0.032, 0.023, 0.043, 0.013, 0.031};
    static const double planet_m[8] = {1.66e-7, 2.45e-6, 3.00e-6, 3.23e-7, 9.55e-4, 2.86e-4, 4.37e-5, 5.15e-5};

    uint64_t rng = 0x501A5C1E2026ULL;

    for (int i = 0; i < 8; ++i) {
        int idx = i + 1;
        double a = planet_a[i];
        double e = planet_e[i];
        double inc = planet_i[i];
        double theta = rand_unit(&rng) * 2.0 * M_PI;

        double r = a * (1.0 - e); // perihelion start
        double v_peri = sqrt((1.0 + e) / (a * (1.0 - e)));

        double cth = cos(theta);
        double sth = sin(theta);
        double cinc = cos(inc);
        double sinc = sin(inc);

        s->px[idx] = r * cth;
        s->py[idx] = r * sth * cinc;
        s->pz[idx] = r * sth * sinc;

        s->vx[idx] = -v_peri * sth;
        s->vy[idx] = v_peri * cth * cinc;
        s->vz[idx] = v_peri * cth * sinc;
        s->mass[idx] = planet_m[i];
    }

    // 119 asteroid & Kuiper-belt planetesimals
    for (int idx = 9; idx < NBODY_COUNT; ++idx) {
        double u = rand_unit(&rng);
        double a = (idx < 80) ? (2.1 + 1.4 * u) : (30.5 + 16.0 * u);
        double e = 0.01 + 0.16 * rand_unit(&rng);
        double inc = (rand_unit(&rng) - 0.5) * 0.28;
        double theta = rand_unit(&rng) * 2.0 * M_PI;

        double r = a * (1.0 - e);
        double v_peri = sqrt((1.0 + e) / (a * (1.0 - e)));

        double cth = cos(theta);
        double sth = sin(theta);
        double cinc = cos(inc);
        double sinc = sin(inc);

        s->px[idx] = r * cth;
        s->py[idx] = r * sth * cinc;
        s->pz[idx] = r * sth * sinc;

        s->vx[idx] = -v_peri * sth;
        s->vy[idx] = v_peri * cth * cinc;
        s->vz[idx] = v_peri * cth * sinc;
        s->mass[idx] = 1.0e-10 * (0.5 + rand_unit(&rng));
    }

    // Transform to barycentric center-of-mass frame
    double m_tot = 0.0;
    double com_x = 0.0, com_y = 0.0, com_z = 0.0;
    double mom_x = 0.0, mom_y = 0.0, mom_z = 0.0;
    for (int i = 0; i < NBODY_COUNT; ++i) {
        double m = s->mass[i];
        m_tot += m;
        com_x += m * s->px[i];
        com_y += m * s->py[i];
        com_z += m * s->pz[i];
        mom_x += m * s->vx[i];
        mom_y += m * s->vy[i];
        mom_z += m * s->vz[i];
    }
    com_x /= m_tot; com_y /= m_tot; com_z /= m_tot;
    mom_x /= m_tot; mom_y /= m_tot; mom_z /= m_tot;

    for (int i = 0; i < NBODY_COUNT; ++i) {
        s->px[i] -= com_x;
        s->py[i] -= com_y;
        s->pz[i] -= com_z;
        s->vx[i] -= mom_x;
        s->vy[i] -= mom_y;
        s->vz[i] -= mom_z;
        s->ax[i] = 0.0;
        s->ay[i] = 0.0;
        s->az[i] = 0.0;
    }
}
