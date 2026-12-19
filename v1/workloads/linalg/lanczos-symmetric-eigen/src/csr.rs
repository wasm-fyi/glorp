use alloc::vec::Vec;
use libm::sqrt;

pub struct CsrMatrix {
    pub n: usize,
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<usize>,
    pub vals: Vec<f64>,
}

impl CsrMatrix {
    pub fn spmv(&self, x: &[f64], y: &mut [f64]) {
        for i in 0..self.n {
            let mut s = 0.0;
            let p0 = self.row_ptr[i];
            let p1 = self.row_ptr[i + 1];
            for p in p0..p1 {
                s += self.vals[p] * x[self.col_idx[p]];
            }
            y[i] = s;
        }
    }

    pub fn frobenius_norm(&self) -> f64 {
        let mut s = 0.0;
        for &v in &self.vals {
            s += v * v;
        }
        sqrt(s)
    }
}

pub fn dot(a: &[f64], b: &[f64]) -> f64 {
    let mut s = 0.0;
    for i in 0..a.len() {
        s += a[i] * b[i];
    }
    s
}

pub fn norm2(a: &[f64]) -> f64 {
    sqrt(dot(a, a))
}
