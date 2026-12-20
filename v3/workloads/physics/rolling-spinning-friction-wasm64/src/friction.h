#ifndef ROLLING_FRICTION_H
#define ROLLING_FRICTION_H

#include <stdint.h>

#define MAX_BODIES 48
#define MAX_CONTACTS 192

typedef enum {
    SHAPE_SPHERE = 0,
    SHAPE_CYLINDER = 1
} ShapeKind;

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float x, y, z, w;
} Quat;

/* Returned across compilation units to exercise Wasm multi-value ABI */
typedef struct {
    float a;
    float b;
} PairF32;

typedef struct {
    ShapeKind kind;
    Vec3 pos;
    Vec3 vel;
    Quat quat;
    Vec3 omega;
    float radius;
    float half_len; /* for cylinder along local Y */
    float inv_mass;
    Vec3 inv_inertia_local;
    float mu_slide;
    float mu_roll;
    float mu_spin;
    float restitution;
    int fixed;
} Body;

typedef struct {
    int b0;
    int b1;
    Vec3 pt;
    Vec3 n;   /* normal pointing from b1 to b0 (or from plane into b0) */
    Vec3 t1;
    Vec3 t2;
    Vec3 r0;
    Vec3 r1;
    float pen;
    float eff_mass_n;
    float eff_mass_t1;
    float eff_mass_t2;
    float eff_ang_n;   /* torsional spinning effective inertia */
    float eff_ang_t1;  /* rolling axis 1 effective inertia */
    float eff_ang_t2;  /* rolling axis 2 effective inertia */
    float bias_n;
    float lambda_n;
    float lambda_t1;
    float lambda_t2;
    float lambda_spin;
    float lambda_roll1;
    float lambda_roll2;
    float mu_slide;
    float mu_roll;
    float mu_spin;
    float eff_radius;
} Contact;

typedef struct {
    Vec3 normal;
    float d; /* plane equation: dot(normal, x) >= d */
    float mu_slide;
    float mu_roll;
    float mu_spin;
} Plane;

typedef struct {
    Body bodies[MAX_BODIES];
    Contact contacts[MAX_CONTACTS];
    Plane plane;
    int num_bodies;
    int num_contacts;
    Vec3 gravity;
} RollWorld;

void rw_init(RollWorld *w, Vec3 plane_n, float plane_d);
int rw_add_sphere(RollWorld *w, Vec3 pos, float radius, float mass, float mu_s, float mu_r, float mu_sp);
int rw_add_cylinder(RollWorld *w, Vec3 pos, Quat q, float radius, float half_len, float mass, float mu_s, float mu_r, float mu_sp);
void rw_step(RollWorld *w, float dt, int solver_iters);
uint64_t rw_hash(const RollWorld *w, uint64_t seed);

/* Multi-value + SIMD helpers */
PairF32 clamp_2d_cone(float x, float y, float radius);
void simd_integrate_bodies(Body *bodies, int count, Vec3 gravity, float dt);
uint64_t simd_hash_bodies(const Body *bodies, int count, uint64_t seed);

uint64_t run_scene_flat_stop(uint64_t h);
uint64_t run_scene_ramp_repose(uint64_t h);
uint64_t run_scene_billiards_logs(uint64_t h);

#endif
