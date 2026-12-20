use alloc::vec;
use alloc::vec::Vec;
use crate::dataset::Dataset;

#[derive(Clone, Copy, Debug)]
pub struct DecisionStump {
    pub feature: u16,
    pub left_class: u8,
    pub right_class: u8,
    pub threshold: f64,
    pub alpha: f64,
    pub weighted_err: f64,
}

impl DecisionStump {
    #[inline]
    pub fn predict_sample(&self, row: &[f64]) -> u8 {
        if row[self.feature as usize] <= self.threshold {
            self.left_class
        } else {
            self.right_class
        }
    }
}

pub struct SammeEnsemble {
    pub n_classes: usize,
    pub stumps: Vec<DecisionStump>,
    pub train_errors: Vec<f64>,
}

/// Precomputes sorted sample indices per feature for O(D * N) threshold sweeps per round.
fn build_sorted_indices(ds: &Dataset) -> Vec<Vec<u32>> {
    let n = ds.n_samples;
    let d = ds.n_features;
    let mut all = Vec::with_capacity(d);
    for f in 0..d {
        let mut idx: Vec<u32> = (0..n as u32).collect();
        idx.sort_by(|&a, &b| {
            let va = ds.x[a as usize * d + f];
            let vb = ds.x[b as usize * d + f];
            va.total_cmp(&vb)
        });
        all.push(idx);
    }
    all
}

#[inline]
fn argmax_class(weights: &[f64]) -> (u8, f64) {
    let mut best_c = 0usize;
    let mut best_w = -1.0f64;
    for (c, &w) in weights.iter().enumerate() {
        if w > best_w {
            best_w = w;
            best_c = c;
        }
    }
    (best_c as u8, best_w)
}

pub fn train_samme(ds: &Dataset, n_estimators: usize, learning_rate: f64) -> SammeEnsemble {
    let n = ds.n_samples;
    let d = ds.n_features;
    let k = ds.n_classes;
    let sorted = build_sorted_indices(ds);

    let mut weights = vec![1.0 / (n as f64); n];
    let mut stumps = Vec::with_capacity(n_estimators);
    let mut train_errors = Vec::with_capacity(n_estimators);

    let mut total_cls_w = vec![0.0f64; k];
    let mut left_w = vec![0.0f64; k];
    let mut right_w = vec![0.0f64; k];

    // Running ensemble scores for training error monitoring
    let mut train_scores = vec![0.0f64; n * k];
    let log_km1 = libm::log((k - 1) as f64);
    let random_err = 1.0 - 1.0 / (k as f64);

    for _round in 0..n_estimators {
        total_cls_w.fill(0.0);
        for i in 0..n {
            total_cls_w[ds.y[i] as usize] += weights[i];
        }

        let mut best_stump = DecisionStump {
            feature: 0,
            left_class: 0,
            right_class: 0,
            threshold: 0.0,
            alpha: 0.0,
            weighted_err: 1.0,
        };

        for f in 0..d {
            left_w.fill(0.0);
            right_w.copy_from_slice(&total_cls_w);
            let order = &sorted[f];

            for pos in 0..(n - 1) {
                let idx = order[pos] as usize;
                let next_idx = order[pos + 1] as usize;
                let cls = ds.y[idx] as usize;
                let w = weights[idx];
                left_w[cls] += w;
                right_w[cls] -= w;

                let v_cur = ds.x[idx * d + f];
                let v_next = ds.x[next_idx * d + f];
                if v_next - v_cur <= 1e-12 {
                    continue;
                }

                let (lc, lw_best) = argmax_class(&left_w);
                let (rc, rw_best) = argmax_class(&right_w);
                let err = (1.0 - (lw_best + rw_best)).max(0.0);
                if err < best_stump.weighted_err {
                    best_stump.feature = f as u16;
                    best_stump.left_class = lc;
                    best_stump.right_class = rc;
                    best_stump.threshold = 0.5 * (v_cur + v_next);
                    best_stump.weighted_err = err;
                }
            }
        }

        let err = best_stump.weighted_err.clamp(1e-9, 1.0 - 1e-9);
        if err >= random_err - 1e-9 {
            break;
        }

        let alpha = learning_rate * (libm::log((1.0 - err) / err) + log_km1);
        best_stump.alpha = alpha;

        let exp_alpha = libm::exp(alpha);
        let mut w_sum = 0.0f64;
        let mut train_wrong = 0usize;

        for i in 0..n {
            let row = &ds.x[i * d..(i + 1) * d];
            let pred = best_stump.predict_sample(row);
            train_scores[i * k + pred as usize] += alpha;
            if pred != ds.y[i] {
                weights[i] *= exp_alpha;
            }
            w_sum += weights[i];

            let (ens_pred, _) = argmax_class(&train_scores[i * k..(i + 1) * k]);
            if ens_pred != ds.y[i] as u8 {
                train_wrong += 1;
            }
        }

        if w_sum > 0.0 {
            let inv = 1.0 / w_sum;
            for w in weights.iter_mut() {
                *w *= inv;
            }
        }

        stumps.push(best_stump);
        train_errors.push((train_wrong as f64) / (n as f64));
    }

    SammeEnsemble {
        n_classes: k,
        stumps,
        train_errors,
    }
}

impl SammeEnsemble {
    pub fn predict_with_margins(&self, ds: &Dataset) -> (Vec<u8>, Vec<f64>, usize) {
        let n = ds.n_samples;
        let d = ds.n_features;
        let k = self.n_classes;
        let mut preds = Vec::with_capacity(n);
        let mut margins = Vec::with_capacity(n);
        let mut class_scores = vec![0.0f64; k];
        let mut correct = 0usize;

        for i in 0..n {
            class_scores.fill(0.0);
            let row = &ds.x[i * d..(i + 1) * d];
            for s in &self.stumps {
                let c = s.predict_sample(row) as usize;
                class_scores[c] += s.alpha;
            }

            let mut best_c = 0usize;
            let mut best_s = f64::NEG_INFINITY;
            let mut second_s = f64::NEG_INFINITY;
            for (c, &sc) in class_scores.iter().enumerate() {
                if sc > best_s {
                    second_s = best_s;
                    best_s = sc;
                    best_c = c;
                } else if sc > second_s {
                    second_s = sc;
                }
            }

            let pred = best_c as u8;
            if pred == ds.y[i] {
                correct += 1;
            }
            preds.push(pred);
            margins.push(best_s - second_s);
        }

        (preds, margins, correct)
    }
}
