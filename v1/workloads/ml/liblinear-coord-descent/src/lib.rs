#![no_std]

extern crate alloc;

mod alloc_bump;
mod csr;
mod dcd;

use alloc::vec;
use core::panic::PanicInfo;
use libm::{fabs, round};
use xxhash_rust::xxh64::Xxh64;

use alloc_bump::reset_heap;
use csr::{generate_sparse_text_corpus, CsrMatrix};
use dcd::{eval_accuracy, solve_l2_logistic_dcd, solve_linear_svm_dcd, SvmLoss};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn hash_f64(h: &mut Xxh64, v: f64) {
    let q = round(v * 1_048_576.0) as i64;
    h.update(&q.to_le_bytes());
}

fn verify_kat() -> bool {
    // 1. Linearly separable 2D+bias CSR fixture
    let mut x = CsrMatrix::new(3);
    x.push_row(&[(0, 2.0), (1, 1.0), (2, 1.0)]);
    x.push_row(&[(0, 1.5), (1, 2.0), (2, 1.0)]);
    x.push_row(&[(0, 3.0), (1, 0.5), (2, 1.0)]);
    x.push_row(&[(0, -2.0), (1, -1.0), (2, 1.0)]);
    x.push_row(&[(0, -1.5), (1, -2.0), (2, 1.0)]);
    x.push_row(&[(0, -3.0), (1, -0.5), (2, 1.0)]);
    let y = vec![1i8, 1, 1, -1, -1, -1];

    let sol_l2 = solve_linear_svm_dcd(&x, &y, SvmLoss::L2, 10.0, 1e-6, 400, 0x1111);
    let sol_l1 = solve_linear_svm_dcd(&x, &y, SvmLoss::L1, 10.0, 1e-6, 400, 0x2222);

    // Strong duality: primal_obj ~= dual_obj
    if fabs(sol_l2.primal_obj - sol_l2.dual_obj) > 1e-3 {
        return false;
    }
    if fabs(sol_l1.primal_obj - sol_l1.dual_obj) > 1e-3 {
        return false;
    }

    let (c1, n1) = eval_accuracy(&x, &y, &sol_l2.w);
    let (c2, n2) = eval_accuracy(&x, &y, &sol_l1.w);
    c1 == n1 && c2 == n2
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_kat() {
        return 0xDEAD_0005;
    }

    // Generate sparse text classification train & test splits
    let vocab_size = 256usize;
    let (x_train, y_train) = generate_sparse_text_corpus(360, vocab_size, 0x5EED_7E87_0001);
    let (x_test, y_test) = generate_sparse_text_corpus(120, vocab_size, 0x5EED_7E87_0002);

    let sol_l1 = solve_linear_svm_dcd(
        &x_train,
        &y_train,
        SvmLoss::L1,
        1.0,
        1e-4,
        120,
        0xAA01_0001,
    );
    let sol_l2 = solve_linear_svm_dcd(
        &x_train,
        &y_train,
        SvmLoss::L2,
        2.0,
        1e-4,
        120,
        0xAA02_0002,
    );
    let sol_lr = solve_l2_logistic_dcd(
        &x_train,
        &y_train,
        2.0,
        1e-4,
        60,
        0xAA03_0003,
    );

    let (acc_l1, tot) = eval_accuracy(&x_test, &y_test, &sol_l1.w);
    let (acc_l2, _) = eval_accuracy(&x_test, &y_test, &sol_l2.w);
    let (acc_lr, _) = eval_accuracy(&x_test, &y_test, &sol_lr.w);

    // Sanity: classifiers must generalize well on test split (>80%)
    if acc_l1 * 10 < tot * 8 || acc_l2 * 10 < tot * 8 || acc_lr * 10 < tot * 8 {
        return 0xDEAD_0006;
    }

    let mut hasher = Xxh64::new(0x11B1_1EAE_DC0D_E570);
    for sol in [&sol_l1, &sol_l2, &sol_lr] {
        hasher.update(&(sol.iterations as u64).to_le_bytes());
        hash_f64(&mut hasher, sol.primal_obj);
        hash_f64(&mut hasher, sol.dual_obj);
        for &wi in &sol.w {
            hash_f64(&mut hasher, wi);
        }
        for &ai in &sol.alpha {
            hash_f64(&mut hasher, ai);
        }
    }
    hasher.update(&(acc_l1 as u32).to_le_bytes());
    hasher.update(&(acc_l2 as u32).to_le_bytes());
    hasher.update(&(acc_lr as u32).to_le_bytes());

    hasher.digest()
}
