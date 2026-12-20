#ifndef SPGEMM_GUSTAVSON_H
#define SPGEMM_GUSTAVSON_H

#include "csr.h"

/* Computes exact sparse matrix-matrix product C = A * B using Gustavson's
 * two-pass row-wise symbolic counting + dense SPA marker merging. */
CsrMat spgemm_gustavson(const CsrMat *a, const CsrMat *b);

#endif /* SPGEMM_GUSTAVSON_H */
