mod orb_sim;
mod vocab_builder;

use orb_sim::{generate_slam_sequence, OrbDesc};
use rustc_hash::FxHashMap;
use vocab_builder::build_vocab_tree;
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "gc_dbow2")]
extern "C" {
    fn gc_vocab_reset(max_nodes: i32, num_words: i32);
    fn gc_vocab_create_node(
        nid: i32,
        word_id: i32,
        idf: f64,
        c0: i64,
        c1: i64,
        c2: i64,
        c3: i64,
        is_leaf: i32,
    );
    fn gc_vocab_link_child(parent_id: i32, slot: i32, child_id: i32);
    fn gc_vocab_quantize(d0: i64, d1: i64, d2: i64, d3: i64) -> i32;
    fn gc_inv_add_posting(word_id: i32, kf_id: i32, weight: f64);
    fn gc_inv_score_word(word_id: i32, q_w: f64, max_kf: i32, scores_ptr: *mut f64);
    fn gc_vocab_digest() -> u64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let (landmarks, keyframes) = generate_slam_sequence(0xDB02_51A3_0001u64);

    // Collect training ORB descriptors from landmarks + sampled keyframe observations
    let mut training: Vec<OrbDesc> = Vec::with_capacity(3200);
    for lm in &landmarks {
        training.push(lm.desc);
    }
    for (idx, kf) in keyframes.iter().enumerate() {
        if idx % 2 == 0 {
            for d in kf.desc_list.iter().take(40) {
                training.push(*d);
            }
        }
    }

    let mut nodes = build_vocab_tree(&training, 0x70CA_B123u64);
    let mut max_word_id = 0i32;
    for n in &nodes {
        if n.word_id > max_word_id {
            max_word_id = n.word_id;
        }
    }
    let num_words = (max_word_id + 1) as usize;

    // Upload vocabulary tree to WasmGC
    unsafe {
        gc_vocab_reset(nodes.len() as i32 + 4, num_words as i32);
        for n in &nodes {
            let is_leaf = if n.children.is_empty() { 1 } else { 0 };
            gc_vocab_create_node(
                n.id as i32,
                n.word_id,
                n.idf,
                n.centroid[0] as i64,
                n.centroid[1] as i64,
                n.centroid[2] as i64,
                n.centroid[3] as i64,
                is_leaf,
            );
        }
        for n in &nodes {
            for (slot, &cid) in n.children.iter().enumerate() {
                if slot < 10 {
                    gc_vocab_link_child(n.id as i32, slot as i32, cid as i32);
                }
            }
        }
    }

    // First pass on early keyframes to compute empirical IDF weights
    let mut doc_freq = vec![0u32; num_words];
    let mut kf_words: Vec<Vec<(i32, u32)>> = Vec::with_capacity(keyframes.len());
    for kf in &keyframes {
        let mut counts: FxHashMap<i32, u32> = FxHashMap::default();
        for d in &kf.desc_list {
            let wid = unsafe {
                gc_vocab_quantize(d[0] as i64, d[1] as i64, d[2] as i64, d[3] as i64)
            };
            if wid >= 0 && (wid as usize) < num_words {
                *counts.entry(wid).or_insert(0) += 1;
            }
        }
        for (&wid, _) in &counts {
            doc_freq[wid as usize] += 1;
        }
        let mut vec_w: Vec<(i32, u32)> = counts.into_iter().collect();
        vec_w.sort_unstable_by_key(|x| x.0);
        kf_words.push(vec_w);
    }

    let n_docs = keyframes.len() as f64;
    let mut idf = vec![1.0f64; num_words];
    for (w, &df) in doc_freq.iter().enumerate() {
        idf[w] = libm::log((n_docs + 1.0) / (df as f64 + 1.0)) + 0.1;
    }
    for n in &mut nodes {
        if n.word_id >= 0 {
            n.idf = idf[n.word_id as usize];
        }
    }

    // Sequential DBoW2 loop closure query + inverted index insertion
    let mut scores = vec![0.0f64; keyframes.len()];
    let mut detected_loops: Vec<(u32, u32, u32)> = Vec::new();
    let mut prev_match: Option<usize> = None;
    let mut streak = 0u32;

    for (kf_idx, words) in kf_words.iter().enumerate() {
        // Compute L1-normalized TF-IDF BoW vector
        let total_feats = keyframes[kf_idx].desc_list.len().max(1) as f64;
        let mut bow: Vec<(i32, f64)> = Vec::with_capacity(words.len());
        let mut l1_norm = 0.0f64;
        for &(wid, cnt) in words {
            let w = (cnt as f64 / total_feats) * idf[wid as usize];
            l1_norm += w;
            bow.push((wid, w));
        }
        if l1_norm > 1e-12 {
            for (_, w) in &mut bow {
                *w /= l1_norm;
            }
        }

        // Query GC inverted index excluding recent temporal window (|kf - cand| < 16)
        if kf_idx >= 16 {
            let max_cand = kf_idx - 16;
            scores[..kf_idx].fill(0.0);
            for &(wid, qw) in &bow {
                unsafe {
                    gc_inv_score_word(wid, qw, max_cand as i32, scores.as_mut_ptr());
                }
            }

            // Island grouping over temporal neighbors (window +/- 2 keyframes)
            let mut best_cand = 0usize;
            let mut best_island_score = 0.0f64;
            for c in 0..max_cand {
                let mut isl = scores[c];
                if c > 0 {
                    isl += 0.5 * scores[c - 1];
                }
                if c + 1 < max_cand {
                    isl += 0.5 * scores[c + 1];
                }
                if isl > best_island_score {
                    best_island_score = isl;
                    best_cand = c;
                }
            }

            // Temporal consistency verification (2+ consecutive consistent candidates)
            if scores[best_cand] > 0.08 {
                if let Some(pm) = prev_match {
                    if best_cand.abs_diff(pm) <= 4 {
                        streak += 1;
                    } else {
                        streak = 1;
                    }
                } else {
                    streak = 1;
                }
                prev_match = Some(best_cand);
                if streak >= 2 {
                    // Geometric verification: count shared covisible 3D landmarks & pose proximity
                    let q_kf = &keyframes[kf_idx];
                    let m_kf = &keyframes[best_cand];
                    let mut shared = 0u32;
                    for &lid in &q_kf.landmark_ids {
                        if lid != u32::MAX && m_kf.landmark_ids.contains(&lid) {
                            shared += 1;
                        }
                    }
                    let dist_mm = (q_kf.pose_pos.distance(m_kf.pose_pos) * 100.0) as u32;
                    let q_score = (best_island_score * 10000.0) as u32;
                    if shared >= 6 {
                        detected_loops.push((q_kf.kf_id as u32, m_kf.kf_id as u32, q_score ^ (shared << 16) ^ dist_mm));
                    }
                }
            } else {
                streak = 0;
                prev_match = None;
            }
        }

        // Insert current keyframe's BoW words into GC inverted index
        for &(wid, w) in &bow {
            unsafe {
                gc_inv_add_posting(wid, kf_idx as i32, w);
            }
        }
    }

    let mut hash_buf: Vec<u64> = Vec::with_capacity(detected_loops.len() * 3 + 4);
    hash_buf.push(detected_loops.len() as u64);
    for (q, m, s) in &detected_loops {
        hash_buf.push(*q as u64);
        hash_buf.push(*m as u64);
        hash_buf.push(*s as u64);
    }
    let byte_slice = unsafe {
        core::slice::from_raw_parts(hash_buf.as_ptr() as *const u8, hash_buf.len() * 8)
    };
    let h_rust = xxh64(byte_slice, 0xDB02_0001u64);
    let h_gc = unsafe { gc_vocab_digest() };
    h_rust ^ h_gc.rotate_left(19)
}
