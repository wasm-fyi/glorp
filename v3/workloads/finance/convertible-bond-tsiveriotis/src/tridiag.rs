/// Thomas tridiagonal system solver: A * x = d where A has sub-diagonal `a`,
/// diagonal `b`, super-diagonal `c`. Uses scratch buffers to avoid allocations.
pub fn solve_tridiagonal(
    a: &[f64],
    b: &[f64],
    c: &[f64],
    d: &[f64],
    c_prime: &mut [f64],
    d_prime: &mut [f64],
    x: &mut [f64],
) {
    let n = b.len();
    if n == 0 {
        return;
    }

    let inv0 = 1.0 / b[0];
    c_prime[0] = c[0] * inv0;
    d_prime[0] = d[0] * inv0;

    for i in 1..n {
        let denom = b[i] - a[i] * c_prime[i - 1];
        let inv = 1.0 / denom;
        c_prime[i] = if i + 1 < n { c[i] * inv } else { 0.0 };
        d_prime[i] = (d[i] - a[i] * d_prime[i - 1]) * inv;
    }

    x[n - 1] = d_prime[n - 1];
    for i in (0..(n - 1)).rev() {
        x[i] = d_prime[i] - c_prime[i] * x[i + 1];
    }
}

/// Apply discrete dividend jump S -> S - D via piecewise-linear grid interpolation
pub fn shift_for_dividend(s_grid: &[f64], vals: &mut [f64], work: &mut [f64], div_amt: f64) {
    let n = s_grid.len();
    work.copy_from_slice(vals);
    for i in 0..n {
        // After ex-dividend date, stock drops by div_amt; look up pre-div value at S + D?
        // Backward induction moves from t+dt to t: S(t+) = S(t-) - D => V(t-, S) = V(t+, S - D)
        let s_target = (s_grid[i] - div_amt).max(s_grid[0]);
        let mut lo = 0usize;
        let mut hi = n - 1;
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1;
            if s_grid[mid] <= s_target {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        let span = s_grid[hi] - s_grid[lo];
        let w = if span > 1e-12 {
            (s_target - s_grid[lo]) / span
        } else {
            0.0
        };
        vals[i] = work[lo] + w * (work[hi] - work[lo]);
    }
}
