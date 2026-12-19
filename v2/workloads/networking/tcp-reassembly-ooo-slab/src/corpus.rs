use crate::seq::TcpSegment;
use bytes::Bytes;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use std::vec::Vec;

pub struct FlowCorpus {
    pub isn: u32,
    pub ground_truth: Vec<u8>,
    pub wire_segments: Vec<TcpSegment>,
}

pub fn generate_flow(seed: u64, isn: u32, total_len: usize) -> FlowCorpus {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut ground_truth = vec![0u8; total_len];
    rng.fill_bytes(&mut ground_truth);

    let full_bytes = Bytes::from(ground_truth.clone());
    let mut orig_segs: Vec<TcpSegment> = Vec::new();
    let mut off = 0usize;
    while off < total_len {
        let mss = 256 + ((rng.next_u32() as usize) % 900);
        let take = mss.min(total_len - off);
        let is_fin = off + take == total_len;
        orig_segs.push(TcpSegment {
            seq: isn.wrapping_add(off as u32),
            fin: is_fin,
            payload: full_bytes.slice(off..off + take),
        });
        off += take;
    }

    // Reorder windows of segments, inject partial overlapping retransmissions and duplicates
    let mut wire_segments: Vec<TcpSegment> = Vec::with_capacity(orig_segs.len() * 2);
    let mut idx = 0usize;
    while idx < orig_segs.len() {
        let win = (3 + (rng.next_u32() as usize) % 6).min(orig_segs.len() - idx);
        let mut window: Vec<TcpSegment> = orig_segs[idx..idx + win].to_vec();

        // Fisher-Yates shuffle within the window to create OOO gaps & bridging segments
        for i in (1..window.len()).rev() {
            let j = (rng.next_u32() as usize) % (i + 1);
            window.swap(i, j);
        }

        for (k, seg) in window.iter().enumerate() {
            wire_segments.push(seg.clone());
            // Inject overlapping re-segmentation / duplicate every 4th packet
            if k % 4 == 1 && seg.payload.len() > 64 {
                let split = seg.payload.len() / 2;
                wire_segments.push(TcpSegment {
                    seq: seg.seq.wrapping_add((split / 2) as u32),
                    fin: false,
                    payload: seg.payload.slice(split / 2..),
                });
            }
        }
        idx += win;
    }

    // Re-send a few early segments to test duplicate trimming
    for i in (0..orig_segs.len()).step_by(9) {
        wire_segments.push(orig_segs[i].clone());
    }

    FlowCorpus {
        isn,
        ground_truth,
        wire_segments,
    }
}
