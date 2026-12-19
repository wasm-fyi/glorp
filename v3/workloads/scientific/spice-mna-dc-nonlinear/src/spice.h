#ifndef SPICE_H
#define SPICE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define MAX_NODES 24
#define MAX_VSRCS 8
#define MAX_MNA_DIM (MAX_NODES + MAX_VSRCS)
#define MAX_DEVS 48
#define MAX_CSR_NNZ 512

typedef enum {
    DEV_RES = 0,
    DEV_VSRC = 1,
    DEV_ISRC = 2,
    DEV_DIODE = 3,
    DEV_NMOS = 4,
    DEV_PMOS = 5
} DevType;

typedef struct {
    DevType type;
    int n0; /* R+: p, V+: p, I: from, D: anode,   MOS: drain  */
    int n1; /* R-: n, V-: n, I: to,   D: cathode, MOS: gate   */
    int n2; /* MOS: source */
    int branch_idx; /* for VSRC: index into branch current unknowns */
    double p0; /* R: ohms, VSRC: V, ISRC: A, Diode: Is, MOS: kp*(W/L) */
    double p1; /* Diode: n_ideality, MOS: Vth */
    double p2; /* MOS: lambda */
} Device;

typedef struct {
    int num_nodes;  /* non-ground nodes 1..num_nodes (node 0 is GND) */
    int num_vsrcs;
    int dim;        /* num_nodes + num_vsrcs */
    int num_devs;
    Device devs[MAX_DEVS];
} Circuit;

/* Compressed Sparse Row (CSR) MNA matrix with dynamic stamp accumulation */
typedef struct {
    int dim;
    int nnz;
    int row_ptr[MAX_MNA_DIM + 1];
    int col_idx[MAX_CSR_NNZ];
    double vals[MAX_CSR_NNZ];
    double rhs[MAX_MNA_DIM];
} CsrMna;

/* Dense LU workspace populated from CSR matrix for partial-pivoting solve */
typedef struct {
    int dim;
    double a[MAX_MNA_DIM * MAX_MNA_DIM];
    double b[MAX_MNA_DIM];
    double x[MAX_MNA_DIM];
} MnaDenseSolve;

typedef struct {
    int converged;
    int total_iters;
    double max_kcl_res;
    double x[MAX_MNA_DIM];
    double prev_diode_vd[MAX_DEVS];
    double prev_mos_vgs[MAX_DEVS];
    double prev_mos_vds[MAX_DEVS];
    uint32_t region_mask;
} DcSolveResult;

/* Secondary Wasm 3.0 multi-memory bank functions (from mna_mem.wat) */
extern void mna_mem_reset(void);
extern void mna_mem_archive_op(uint32_t slot, const double *vals, uint32_t count);
extern uint64_t mna_mem_digest(uint32_t num_slots);

/* sparse_lu.c */
void csr_init(CsrMna *m, int dim);
void csr_add_entry(CsrMna *m, int r, int c, double v);
void csr_add_rhs(CsrMna *m, int r, double v);
void csr_stamp_conductance(CsrMna *m, int n0, int n1, double g);
void csr_stamp_vccs(CsrMna *m, int out_p, int out_n, int ctrl_p, int ctrl_n, double gm);
void csr_stamp_vsrc(CsrMna *m, int np, int nn, int branch_var, double val);
int csr_solve_lu(const CsrMna *m, double *x_out, double *residual_out);
uint64_t spice_relaxed_hash(const uint8_t *buf, int len, uint64_t seed);

/* devices.c */
double spice_pnjlim(double vnew, double vold, double vt, double vcrit, int *icheck);
double spice_fetlim(double vnew, double vold, double vto);
void stamp_circuit_linearized(
    const Circuit *ckt,
    const double *x_cur,
    double *prev_vd,
    double *prev_vgs,
    double *prev_vds,
    double gmin,
    int limit_steps,
    CsrMna *mna,
    uint32_t *region_mask_out,
    double *kcl_only_rhs_out
);

/* newton.c */
DcSolveResult solve_dc_operating_point(const Circuit *ckt, const double *x_init);

/* netlists.c */
int load_netlist_json(const char *json_str, Circuit *out_ckt, int *sweep_dev_idx,
                      double *sweep_start, double *sweep_stop, int *sweep_steps);
const char *get_netlist_json(int index);
int get_netlist_count(void);

#endif
