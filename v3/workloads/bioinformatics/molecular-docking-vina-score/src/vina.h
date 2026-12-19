#ifndef VINA_H
#define VINA_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

/* AutoDock Vina X-Score atom types */
typedef enum {
    XS_C_H = 0,  /* Hydrophobic carbon */
    XS_C_P = 1,  /* Polar carbon */
    XS_N_D = 2,  /* Nitrogen H-bond donor */
    XS_N_A = 3,  /* Nitrogen H-bond acceptor */
    XS_O_D = 4,  /* Oxygen H-bond donor */
    XS_O_A = 5,  /* Oxygen H-bond acceptor */
    XS_O_DA = 6, /* Oxygen donor+acceptor (hydroxyl) */
    XS_HAL = 7,  /* Halogen (F/Cl) */
    XS_TYPE_COUNT = 8
} XsAtomType;

/* Trott & Olson (2010) AutoDock Vina scoring weights */
#define VINA_W_GAUSS1      (-0.035579f)
#define VINA_W_GAUSS2      (-0.005156f)
#define VINA_W_REPULSION   ( 0.840245f)
#define VINA_W_HYDROPHOBIC (-0.035069f)
#define VINA_W_HBOND       (-0.587439f)
#define VINA_W_ROT         ( 0.058460f)

#define GRID_NX 24
#define GRID_NY 24
#define GRID_NZ 24
#define GRID_SPACING 0.65f
#define GRID_CELLS (GRID_NX * GRID_NY * GRID_NZ)

#define MAX_REC_ATOMS 192
#define MAX_LIG_ATOMS 40
#define MAX_ROT_BONDS 8

typedef struct {
    float x, y, z;
    uint8_t xs_type;
} Atom3D;

typedef struct {
    uint8_t pivot_atom;  /* parent atom index */
    uint8_t axis_atom;   /* child atom defining bond vector */
    uint64_t subtree_mask; /* bitmask of downstream ligand atoms rotated by this torsion */
} RotatableBond;

typedef struct {
    float origin[3];
    float spacing;
    float *grids[XS_TYPE_COUNT]; /* [XS_TYPE_COUNT][GRID_CELLS] */
} AffinityGridBox;

typedef struct {
    Atom3D rec_atoms[MAX_REC_ATOMS];
    int n_rec;
    Atom3D lig_ref[MAX_LIG_ATOMS];
    int n_lig;
    uint64_t nonbond_mask[MAX_LIG_ATOMS]; /* 1-4+ non-bonded intra pairs */
    RotatableBond rot_bonds[MAX_ROT_BONDS];
    int n_rot;
    uint32_t json_atoms_parsed;
} DockingSystem;

typedef struct {
    float pos[3];        /* rigid-body translation */
    float quat[4];       /* unit quaternion (w, x, y, z) */
    float torsions[MAX_ROT_BONDS];
    float e_inter;
    float e_intra;
    float delta_g;
    float rmsd_from_best;
} DockingPose;

DockingSystem *parse_and_build_system(uint64_t *rng);
AffinityGridBox *build_affinity_grids_simd(const DockingSystem *sys);
float eval_pose_energy_and_grad(
    const DockingSystem *sys,
    const AffinityGridBox *box,
    const DockingPose *pose,
    Atom3D *coords_out,
    float *grad_pos,
    float *grad_rot,
    float *grad_tors
);
int run_vina_docking_mc(
    const DockingSystem *sys,
    const AffinityGridBox *box,
    DockingPose *top_poses,
    int max_top,
    uint64_t *rng
);

#endif /* VINA_H */
