mod flowshop;
mod memetic;

use flowshop::{FlowShopInstance, TaillardWorkspace};
use memetic::memetic_ga_solve;
use xxhash_rust::xxh3::xxh3_64;

fn verify_taillard_oracle() -> bool {
    let inst = FlowShopInstance::generate(12, 6, 0x1122334455667788);
    let mut ws = TaillardWorkspace::new(inst.n_jobs, inst.m_pad);
    let seq = [3usize, 7, 1, 9, 0, 5, 11, 2];
    let cand = 4usize;
    let (best_pos, best_cmax) = ws.best_insertion(&inst, &seq, cand);

    let mut brute_best_cmax = i32::MAX;
    for pos in 0..=seq.len() {
        let mut trial = seq.to_vec();
        trial.insert(pos, cand);
        let (cmax, _) = inst.evaluate(&trial);
        if cmax < brute_best_cmax {
            brute_best_cmax = cmax;
        }
    }
    let mut chosen = seq.to_vec();
    chosen.insert(best_pos, cand);
    let (chosen_cmax, _) = inst.evaluate(&chosen);
    best_cmax == brute_best_cmax && chosen_cmax == best_cmax
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_taillard_oracle() {
        return 0xDEAD0001;
    }

    let mut buf = Vec::with_capacity(512);
    let configs = [
        (20usize, 5usize, 18usize, 16usize, 0x9E37_79B9_7F4A_7C15u64),
        (30usize, 8usize, 16usize, 12usize, 0x55AA_3311_CAFE_0001u64),
        (45usize, 10usize, 14usize, 10usize, 0xDEAD_BEEF_1234_5678u64),
    ];

    for (idx, &(n_jobs, n_machines, pop_size, gens, seed)) in configs.iter().enumerate() {
        let inst = FlowShopInstance::generate(n_jobs, n_machines, seed);
        let (neh_cmax, best) = memetic_ga_solve(&inst, seed ^ 0xA5A5_5A5A, pop_size, gens);
        if !inst.verify_perm(&best.perm) {
            return 0xDEAD0010 | idx as u64;
        }
        let (eval_cmax, eval_flow) = inst.evaluate(&best.perm);
        if eval_cmax != best.cmax || eval_flow != best.flowtime || best.cmax > neh_cmax {
            return 0xDEAD0020 | idx as u64;
        }

        buf.extend_from_slice(&neh_cmax.to_le_bytes());
        buf.extend_from_slice(&best.cmax.to_le_bytes());
        buf.extend_from_slice(&best.flowtime.to_le_bytes());
        for &j in &best.perm {
            buf.extend_from_slice(&(j as u32).to_le_bytes());
        }
    }

    xxh3_64(&buf)
}
