#ifndef TCR_H
#define TCR_H

#include <stdint.h>
#include <stddef.h>

enum {
    TCR_FLAG_PRODUCTIVE    = 1u << 0,
    TCR_FLAG_FRAMESHIFT    = 1u << 1,
    TCR_FLAG_STOP_CODON    = 1u << 2,
    TCR_FLAG_REV_COMP      = 1u << 3,
    TCR_FLAG_NO_ANCHOR     = 1u << 4
};

typedef struct {
    const char *name;
    const char *tail_nt;   /* 12-nt germline anchor ending at Cys104 TGT/TGC */
    uint8_t tail_len;
} TcrVGene;

typedef struct {
    const char *name;
    const char *seq_nt;
    uint8_t len;
} TcrDGene;

typedef struct {
    const char *name;
    const char *head_nt;   /* 12-nt germline anchor starting at Phe118-Gly119 */
    uint8_t head_len;
} TcrJGene;

typedef struct {
    uint8_t v_id;
    uint8_t d_id;
    uint8_t j_id;
    uint8_t d_score;
    uint16_t cdr3_nt_len;
    uint16_t cdr3_aa_len;
    uint32_t flags;
    char cdr3_aa[36];
} TcrAnnotation;

/* Imported from src/cdr3_scan.wat via wasm-merge module "scan" */
__attribute__((import_module("scan"), import_name("cdr3_scan_cys_fg_hinted")))
int32_t cdr3_scan_cys_fg_hinted(const char *seq, int32_t len);

char tcr_translate_codon(char a, char b, char c);
int32_t tcr_translate_codon_frame(const char *nt, int32_t nt_len, char *aa_out);
void tcr_reverse_complement(const char *src, char *dst, size_t len);
void tcr_annotate_read(const char *read_nt, size_t read_len, TcrAnnotation *out);

#endif
