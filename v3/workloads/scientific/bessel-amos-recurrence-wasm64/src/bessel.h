#ifndef BESSEL_H
#define BESSEL_H

#define BESSEL_MAX_N 32

/* Computes J_0..J_nmax and Y_0..Y_nmax for x > 0 */
void bessel_jy_seq(int nmax, double x, double *J_out, double *Y_out);

/* Computes I_0..I_nmax and K_0..K_nmax for x > 0 */
void bessel_ik_seq(int nmax, double x, double *I_out, double *K_out);

/* Asymptotic Hankel J_n(x), Y_n(x) for large x */
void bessel_jy_hankel(int n, double x, double *j_val, double *y_val);

#endif
