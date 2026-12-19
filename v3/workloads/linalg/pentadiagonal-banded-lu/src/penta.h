#ifndef PENTA_H
#define PENTA_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t n;
    /* Packed five-diagonal strip: row i has A[i,i-2]=e[i], A[i,i-1]=c[i],
       A[i,i]=d[i], A[i,i+1]=a[i], A[i,i+2]=b[i]. */
    double *e;
    double *c;
    double *d;
    double *a;
    double *b;
} PentaStrip;

/* Wasm 3.0 multi-memory + try_table exception helpers (from penta_mm_exn.wat) */
extern void penta_aux_reset(void);
extern void penta_aux_store_strip(const void *src, uint32_t aux_off, uint32_t nbytes);
extern void penta_aux_load_strip(uint32_t aux_off, void *dst, uint32_t nbytes);
extern int32_t penta_check_pivot_exn(double pivot, int32_t row, int32_t stage);
extern uint32_t penta_aux_fault_digest(void);

#endif
