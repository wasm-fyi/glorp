mod lidar_synth;
mod patchwork;

use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 14695981039346656037;

    for scene in 0..2u32 {
        let pts = lidar_synth::synthesize_64beam_scan(scene);
        let res = patchwork::segment_patchwork(&pts);

        let mut tp = 0usize;
        let mut fp = 0usize;
        let mut fn_cnt = 0usize;
        for (idx, pt) in pts.iter().enumerate() {
            let pred = res.ground_flags[idx] == 1;
            if pred && pt.gt_ground {
                tp += 1;
            } else if pred && !pt.gt_ground {
                fp += 1;
            } else if !pred && pt.gt_ground {
                fn_cnt += 1;
            }
        }

        let precision = (tp as f32) / ((tp + fp).max(1) as f32);
        let recall = (tp as f32) / ((tp + fn_cnt).max(1) as f32);
        if precision < 0.85 || recall < 0.85 {
            return 0xDEAD0001;
        }

        h = (h ^ (res.ground_count as u64)).wrapping_mul(1099511628211);
        h = (h ^ (res.obstacle_count as u64)).wrapping_mul(1099511628211);
        h = (h ^ (res.valid_bins as u64)).wrapping_mul(1099511628211);
        h = (h ^ res.normal_hash_acc).wrapping_mul(1099511628211);
        h ^= xxh3_64(&res.ground_flags);
    }

    h
}
