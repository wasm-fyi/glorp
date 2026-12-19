#ifndef E2LSH_H
#define E2LSH_H

#include <stdint.h>
#include <stddef.h>

#define E2LSH_DIM       64
#define E2LSH_L         12
#define E2LSH_K         6
#define E2LSH_BUCKETS   2048
#define E2LSH_BUCKET_W  4.5f
#define E2LSH_N         1024
#define E2LSH_Q         64
#define E2LSH_TOPK      10

typedef struct {
    float *dataset;        /* N * DIM */
    float *proj_a;         /* L * K * DIM */
    float *proj_b;         /* L * K */
    int32_t *heads;        /* L * E2LSH_BUCKETS */
    int32_t *next_node;    /* L * N */
    int32_t *vec_id;       /* L * N */
    uint64_t *sig_arr;     /* L * N */
    int8_t *q_vecs;        /* N * DIM quantized for relaxed-SIMD screen */
    uint32_t *visit_stamp; /* N */
    uint32_t cur_stamp;
    uint32_t total_nodes;
} E2LSHIndex;

E2LSHIndex *e2lsh_create(uint64_t seed);
void e2lsh_build_corpus(E2LSHIndex *idx, uint64_t seed);
uint64_t e2lsh_evaluate_queries(E2LSHIndex *idx, uint64_t seed);

#endif /* E2LSH_H */
