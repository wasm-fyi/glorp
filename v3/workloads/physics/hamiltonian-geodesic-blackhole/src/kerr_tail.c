#include <stdint.h>

__attribute__((noinline))
static double tail_sum_rec(const double *arr, int32_t idx, int32_t n, double acc) {
    if (idx >= n) return acc;
    __attribute__((musttail))
    return tail_sum_rec(arr, idx + 1, n, acc + arr[idx]);
}

double kerr_tail_sum(const double *arr, int32_t n) {
    return tail_sum_rec(arr, 0, n, 0.0);
}
