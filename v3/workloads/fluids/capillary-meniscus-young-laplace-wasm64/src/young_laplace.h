#ifndef YOUNG_LAPLACE_H
#define YOUNG_LAPLACE_H

#include <stdint.h>
#include <stdbool.h>

typedef enum {
    REGIME_SESSILE_DROP = 0,
    REGIME_PENDANT_DROP = 1,
    REGIME_LIQUID_BRIDGE = 2
} CapillaryRegime;

typedef struct {
    double s;
    double r;
    double z;
    double phi;
} ProfileState;

typedef struct {
    CapillaryRegime regime;
    double bond;          /* Bond number Bo = rho * g * L^2 / gamma */
    double apex_curv;     /* Dimensionless apex curvature b (or initial slope for bridge) */
    double target_angle;  /* Contact angle theta_c in radians */
    double target_radius; /* Target radius (for bridge upper plate or wetted footprint) */
    double bridge_height; /* Target height H for liquid bridge */
    double ds;            /* Arc-length step */
    int max_steps;
} ShootingConfig;

typedef struct {
    bool converged;
    int steps;
    double s_end;
    double r_end;
    double z_end;
    double phi_end;
    double max_radius;
    double neck_radius;
    double volume;
    double surface_area;
    double laplace_residual;
    uint64_t profile_hash;
} DropProfileResult;

void yl_integrate_drop(const ShootingConfig *cfg, DropProfileResult *out);
void yl_integrate_bridge(const ShootingConfig *cfg, double r0, double phi0, DropProfileResult *out);

bool yl_shoot_sessile_for_volume(double bond, double contact_angle_rad, double target_vol,
                                 double *out_b, DropProfileResult *out_res);
bool yl_shoot_pendant_to_radius(double bond, double needle_radius, double target_height,
                                double *out_b, DropProfileResult *out_res);
bool yl_shoot_liquid_bridge(double r0, double r1, double height, double bond,
                            double *out_phi0, DropProfileResult *out_res);

#endif
