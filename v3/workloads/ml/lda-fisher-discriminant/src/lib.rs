mod dataset;
mod scatter;
mod solver;

use dataset::{synthesize_multiclass_dataset, FEAT_DIM, NUM_CLASSES};
use scatter::compute_scatter_matrices;
use solver::{evaluate_nearest_centroid, fit_regularized_lda, project_samples};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ds = synthesize_multiclass_dataset(0x4C44_415F_4649_5348u64);
    let scatter = compute_scatter_matrices(&ds.train_x, &ds.train_y, FEAT_DIM, NUM_CLASSES);

    let mut digest = 0xCBF29CE484222325u64;
    for &cnt in &scatter.class_counts {
        digest = mix64(digest, cnt as u64);
    }
    let shrinkages = [0.02f64, 0.08f64, 0.20f64];

    for (idx, &shrink) in shrinkages.iter().enumerate() {
        let model = fit_regularized_lda(&scatter, FEAT_DIM, NUM_CLASSES, shrink, 1e-4);
        let z_train = project_samples(&model, &scatter.global_mean, &ds.train_x, ds.train_y.len());
        let z_test = project_samples(&model, &scatter.global_mean, &ds.test_x, ds.test_y.len());

        let (train_ok, train_margin) = evaluate_nearest_centroid(
            &z_train,
            &ds.train_y,
            &model.proj_centroids,
            NUM_CLASSES,
            model.n_comp,
        );
        let (test_ok, test_margin) = evaluate_nearest_centroid(
            &z_test,
            &ds.test_y,
            &model.proj_centroids,
            NUM_CLASSES,
            model.n_comp,
        );

        digest = mix64(digest, train_ok as u64);
        digest = mix64(digest, test_ok as u64);
        digest = mix64(digest, libm::round(model.fisher_ratio * 1000.0) as i64 as u64);
        digest = mix64(digest, libm::round(train_margin * 1000.0) as i64 as u64);
        digest = mix64(digest, libm::round(test_margin * 1000.0) as i64 as u64);

        for &lam in &model.eigenvalues {
            digest = mix64(digest, libm::round(lam * 1000.0) as i64 as u64);
        }

        let mut q_proj = Vec::with_capacity(z_test.len());
        for &v in &z_test {
            q_proj.push(libm::round((v as f64) * 1000.0) as i32);
        }
        let bytes = unsafe {
            core::slice::from_raw_parts(q_proj.as_ptr() as *const u8, q_proj.len() * 4)
        };
        digest = mix64(digest, xxh64(bytes, 0x9001u64 + idx as u64));
    }

    digest
}
