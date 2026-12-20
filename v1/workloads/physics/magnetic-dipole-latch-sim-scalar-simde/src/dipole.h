#ifndef DIPOLE_H
#define DIPOLE_H

#include <stdint.h>
#include <stddef.h>

#define MAX_DIPOLES 64
#define MAX_BODIES 32

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float x, y, z, w;
} Quat;

/* SoA storage for 4-wide SIMD pairwise dipole force/torque kernels */
typedef struct {
    int count;
    int cap_pad; /* padded to multiple of 4 */
    float px[MAX_DIPOLES];
    float py[MAX_DIPOLES];
    float pz[MAX_DIPOLES];
    float vx[MAX_DIPOLES];
    float vy[MAX_DIPOLES];
    float vz[MAX_DIPOLES];
    float mx[MAX_DIPOLES];
    float my[MAX_DIPOLES];
    float mz[MAX_DIPOLES];
    float radius[MAX_DIPOLES];
    float fx[MAX_DIPOLES];
    float fy[MAX_DIPOLES];
    float fz[MAX_DIPOLES];
    float tx[MAX_DIPOLES];
    float ty[MAX_DIPOLES];
    float tz[MAX_DIPOLES];
    float bx[MAX_DIPOLES];
    float by[MAX_DIPOLES];
    float bz[MAX_DIPOLES];
    int32_t body_id[MAX_DIPOLES];
} DipoleSoA;

typedef struct {
    Vec3 pos;
    Vec3 vel;
    Quat quat;
    Vec3 omega;
    Vec3 force;
    Vec3 torque;
    float inv_mass;
    float inv_inertia; /* isotropic sphere/housing approximation or principal scalar */
    float radius;
    float lin_damp;
    float ang_damp;
    int fixed;
    int dipole_start;
    int dipole_count;
} RigidBody;

typedef struct {
    Vec3 local_pos;
    Vec3 local_moment;
    float radius;
    int body_id;
} DipoleAttachment;

typedef struct {
    RigidBody bodies[MAX_BODIES];
    DipoleAttachment attach[MAX_DIPOLES];
    DipoleSoA soa;
    int num_bodies;
    int num_dipoles;
    float mu0_over_4pi;
    float contact_k;
    float contact_c;
    float friction_mu;
} MagWorld;

void mag_world_init(MagWorld *w, float mu_scale);
int mag_add_body(MagWorld *w, Vec3 pos, Quat q, float mass, float radius, int fixed);
int mag_add_dipole(MagWorld *w, int body_id, Vec3 local_pos, Vec3 local_moment, float radius);
void mag_sync_dipoles(MagWorld *w);
void mag_compute_dipole_pairs_simd(DipoleSoA *s, float mu0_4pi, float contact_k, float contact_c);
void mag_step_6dof(MagWorld *w, float dt, float floor_y);
Vec3 quat_rotate(Quat q, Vec3 v);
Quat quat_from_axis_angle(Vec3 axis, float angle);
Quat quat_norm(Quat q);
uint64_t mag_hash_world(const MagWorld *w, uint64_t seed);

uint64_t run_scene_connector_latch(uint64_t h);
uint64_t run_scene_halbach_array(uint64_t h);
uint64_t run_scene_dipole_cluster(uint64_t h);

#endif
