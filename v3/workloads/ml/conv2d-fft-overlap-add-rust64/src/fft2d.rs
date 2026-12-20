use microfft::Complex32;

pub const FFT_N: usize = 32;
pub const FFT_N2: usize = FFT_N * FFT_N;

/// Performs an in-place separable 2D radix-2 forward FFT on a 32x32 complex grid.
pub fn fft2d_32(grid: &mut [Complex32; FFT_N2], col_buf: &mut [Complex32; FFT_N]) {
    for y in 0..FFT_N {
        let row_start = y * FFT_N;
        let row_arr: &mut [Complex32; FFT_N] = (&mut grid[row_start..row_start + FFT_N])
            .try_into()
            .unwrap();
        let _ = microfft::complex::cfft_32(row_arr);
    }

    for x in 0..FFT_N {
        for y in 0..FFT_N {
            col_buf[y] = grid[y * FFT_N + x];
        }
        let _ = microfft::complex::cfft_32(col_buf);
        for y in 0..FFT_N {
            grid[y * FFT_N + x] = col_buf[y];
        }
    }
}

/// Performs an in-place normalized 2D inverse FFT using conjugation symmetry:
/// IFFT(Z) = conj(FFT(conj(Z))) / (N * N).
pub fn ifft2d_32(grid: &mut [Complex32; FFT_N2], col_buf: &mut [Complex32; FFT_N]) {
    for c in grid.iter_mut() {
        c.im = -c.im;
    }

    fft2d_32(grid, col_buf);

    let inv_n2 = 1.0f32 / (FFT_N2 as f32);
    for c in grid.iter_mut() {
        c.re *= inv_n2;
        c.im = -c.im * inv_n2;
    }
}

/// Pointwise complex multiply-accumulate: acc[i] += a[i] * b[i].
#[inline]
pub fn complex_mac_2d(
    acc: &mut [Complex32; FFT_N2],
    a: &[Complex32; FFT_N2],
    b: &[Complex32; FFT_N2],
) {
    for i in 0..FFT_N2 {
        let ar = a[i].re;
        let ai = a[i].im;
        let br = b[i].re;
        let bi = b[i].im;
        acc[i].re += ar * br - ai * bi;
        acc[i].im += ar * bi + ai * br;
    }
}

/// Computes spatial-domain energy sum |x|^2 and spectral energy (1/N^2) sum |X|^2 for Parseval check.
pub fn parseval_energies(
    spatial: &[Complex32; FFT_N2],
    spectral: &[Complex32; FFT_N2],
) -> (f64, f64) {
    let mut e_spatial = 0.0f64;
    let mut e_spectral = 0.0f64;
    for i in 0..FFT_N2 {
        let sr = spatial[i].re as f64;
        let si = spatial[i].im as f64;
        e_spatial += sr * sr + si * si;
        let fr = spectral[i].re as f64;
        let fi = spectral[i].im as f64;
        e_spectral += fr * fr + fi * fi;
    }
    (e_spatial, e_spectral / (FFT_N2 as f64))
}
