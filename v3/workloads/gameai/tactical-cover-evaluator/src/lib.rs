mod arena;
mod cover_eval;
mod raycast;

use arena::build_scenario;
use cover_eval::{assign_squad_cover, evaluate_tactical_candidates};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant_f32(v: f32, scale: f32) -> i64 {
    if !v.is_finite() {
        return 0;
    }
    (v * scale).round() as i64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest_words: Vec<u64> = Vec::with_capacity(256);

    for scenario_id in 0..6usize {
        let mut arena = build_scenario(scenario_id);
        let ranked = evaluate_tactical_candidates(&mut arena);
        let squad = assign_squad_cover(&ranked, 4);

        digest_words.push(scenario_id as u64);
        digest_words.push(arena.candidates.len() as u64);
        digest_words.push(ranked.len() as u64);

        for slot in squad.iter().chain(ranked.iter().take(6)) {
            digest_words.push(slot.gx as u64);
            digest_words.push(slot.gy as u64);
            digest_words.push(slot.cover_mask as u64);
            digest_words.push(quant_f32(slot.total_score, 1000.0) as u64);
            digest_words.push(quant_f32(slot.cover_score, 1000.0) as u64);
            digest_words.push(quant_f32(slot.flank_score, 1000.0) as u64);
            digest_words.push(quant_f32(slot.firing_score, 1000.0) as u64);
        }
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(
            digest_words.as_ptr() as *const u8,
            digest_words.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh64(bytes, 0x5441_4354_4943_3031)
}
