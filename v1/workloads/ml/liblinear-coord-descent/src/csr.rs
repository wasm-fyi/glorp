use alloc::vec::Vec;
use libm::sqrt;
use smallvec::SmallVec;

pub struct CsrMatrix {
    pub num_rows: usize,
    pub num_cols: usize,
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<u32>,
    pub values: Vec<f64>,
}

impl CsrMatrix {
    pub fn new(num_cols: usize) -> Self {
        let mut row_ptr = Vec::with_capacity(512);
        row_ptr.push(0);
        Self {
            num_rows: 0,
            num_cols,
            row_ptr,
            col_idx: Vec::new(),
            values: Vec::new(),
        }
    }

    pub fn push_row(&mut self, entries: &[(u32, f64)]) {
        for &(c, v) in entries {
            self.col_idx.push(c);
            self.values.push(v);
        }
        self.num_rows += 1;
        self.row_ptr.push(self.col_idx.len());
    }

    #[inline]
    pub fn row_slice(&self, row: usize) -> (&[u32], &[f64]) {
        let s = self.row_ptr[row];
        let e = self.row_ptr[row + 1];
        (&self.col_idx[s..e], &self.values[s..e])
    }

    #[inline]
    pub fn row_dot_dense(&self, row: usize, w: &[f64]) -> f64 {
        let (cols, vals) = self.row_slice(row);
        let mut sum = 0.0;
        for i in 0..cols.len() {
            sum += vals[i] * w[cols[i] as usize];
        }
        sum
    }

    #[inline]
    pub fn row_axpy_dense(&self, row: usize, scale: f64, w: &mut [f64]) {
        if scale == 0.0 {
            return;
        }
        let (cols, vals) = self.row_slice(row);
        for i in 0..cols.len() {
            w[cols[i] as usize] += scale * vals[i];
        }
    }

    #[inline]
    pub fn row_norm_sq(&self, row: usize) -> f64 {
        let (_, vals) = self.row_slice(row);
        let mut sum = 0.0;
        for &v in vals {
            sum += v * v;
        }
        sum
    }
}

#[inline]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline]
fn rand01(state: &mut u64) -> f64 {
    ((splitmix64(state) >> 11) as f64) * (1.0 / 9007199254740992.0)
}

/// Synthesizes a sparse bag-of-words / TF-IDF document dataset with `n_docs` rows
/// and `vocab_size` features (last feature index `vocab_size - 1` is bias = 1.0).
pub fn generate_sparse_text_corpus(
    n_docs: usize,
    vocab_size: usize,
    seed: u64,
) -> (CsrMatrix, Vec<i8>) {
    let mut rng = seed;
    let mut mat = CsrMatrix::new(vocab_size);
    let mut labels = Vec::with_capacity(n_docs);
    let word_vocab = vocab_size - 1;
    let half_vocab = word_vocab / 2;

    for doc in 0..n_docs {
        let y: i8 = if (doc & 1) == 0 { 1 } else { -1 };
        // Flip ~4% labels as realistic label noise
        let noisy_y = if (splitmix64(&mut rng) % 25) == 0 { -y } else { y };
        labels.push(noisy_y);

        let mut row_entries: SmallVec<[(u32, f64); 24]> = SmallVec::new();
        let nnz = 10 + ((splitmix64(&mut rng) as usize) % 9);

        // Pick distinctive class tokens + shared background tokens
        for k in 0..nnz {
            let is_signal = k < (nnz * 2) / 3;
            let token = if is_signal {
                let base = if y > 0 { 0 } else { half_vocab };
                base + ((splitmix64(&mut rng) as usize) % half_vocab)
            } else {
                (splitmix64(&mut rng) as usize) % word_vocab
            };
            let weight = 0.4 + 1.2 * rand01(&mut rng);
            row_entries.push((token as u32, weight));
        }

        // Sort by column index and merge duplicate token occurrences (TF aggregation)
        row_entries.sort_unstable_by_key(|e| e.0);
        let mut merged: SmallVec<[(u32, f64); 24]> = SmallVec::new();
        for (col, val) in row_entries {
            if let Some(last) = merged.last_mut() {
                if last.0 == col {
                    last.1 += val;
                    continue;
                }
            }
            merged.push((col, val));
        }

        // L2-normalize word vector and append bias feature 1.0
        let mut norm_sq = 1.0; // bias^2
        for &(_, v) in &merged {
            norm_sq += v * v;
        }
        let inv_norm = 1.0 / sqrt(norm_sq);
        for item in &mut merged {
            item.1 *= inv_norm;
        }
        merged.push(((vocab_size - 1) as u32, inv_norm));
        mat.push_row(&merged);
    }

    (mat, labels)
}
