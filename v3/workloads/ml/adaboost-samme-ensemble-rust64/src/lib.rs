#![no_std]

extern crate alloc;

mod alloc_bump;
mod dataset;
mod samme;

use alloc::vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use dataset::{generate_multiclass_dataset, Dataset};
use samme::train_samme;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_golden_samme() -> bool {
    // 3-class linearly separable axis-aligned problem (6 samples, 2 features)
    let ds = Dataset {
        n_samples: 6,
        n_features: 2,
        n_classes: 3,
        x: vec![
            -2.0, 0.0,
            -1.5, 0.2,
             0.0, 2.0,
             0.2, 1.8,
             2.0, -1.0,
             1.8, -1.2,
        ],
        y: vec![0, 0, 1, 1, 2, 2],
    };
    let ens = train_samme(&ds, 8, 1.0);
    if ens.stumps.is_empty() {
        return false;
    }
    let (preds, _, correct) = ens.predict_with_margins(&ds);
    correct == 6 && preds == [0, 0, 1, 1, 2, 2]
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_golden_samme() {
        return 0xDEAD_0001;
    }

    let train_ds = generate_multiclass_dataset(320, 10, 4, 0xA1B2_C3D4_E5F6_0708);
    let test_ds = generate_multiclass_dataset(160, 10, 4, 0x9988_7766_5544_3322);

    let ensemble = train_samme(&train_ds, 40, 0.85);
    let (preds, margins, test_correct) = ensemble.predict_with_margins(&test_ds);

    // Ensure non-trivial generalization accuracy on 4-class problem (> 75%)
    if test_correct < 120 {
        return 0xDEAD_0002;
    }

    let mut hasher = Xxh64::new(0x5A33_E001_2026_0001);
    hasher.update(&(ensemble.stumps.len() as u64).to_le_bytes());
    hasher.update(&(test_correct as u64).to_le_bytes());

    for s in &ensemble.stumps {
        hasher.update(&s.feature.to_le_bytes());
        hasher.update(&[s.left_class, s.right_class]);
        hasher.update(&s.threshold.to_bits().to_le_bytes());
        hasher.update(&s.alpha.to_bits().to_le_bytes());
        hasher.update(&s.weighted_err.to_bits().to_le_bytes());
    }

    for &err in &ensemble.train_errors {
        hasher.update(&err.to_bits().to_le_bytes());
    }

    hasher.update(&preds);
    for &m in &margins {
        hasher.update(&m.to_bits().to_le_bytes());
    }

    hasher.digest()
}
