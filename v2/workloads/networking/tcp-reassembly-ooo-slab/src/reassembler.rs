use crate::seq::{seq_diff, seq_ge, seq_gt, seq_le, seq_lt, SackBlock, TcpSegment};
use crate::slab::{SlabHandle, SlabPool, SLAB_CAP};
use smallvec::SmallVec;
use std::collections::BTreeMap;
use std::vec::Vec;

#[derive(Clone, Copy, Debug)]
struct OooInterval {
    start_seq: u32,
    end_seq: u32,
    slab: SlabHandle,
    stamp: u64,
}

pub struct TcpReassembler {
    base_isn: u32,
    pub rcv_nxt: u32,
    fin_seq: Option<u32>,
    pub fin_delivered: bool,
    /// Keyed by monotonic offset from base_isn (wraps cleanly within 2GiB window).
    intervals: BTreeMap<u32, OooInterval>,
    pool: SlabPool,
    pub delivered: Vec<u8>,
    pub sack_history: SmallVec<[SackBlock; 8]>,
    op_stamp: u64,
    pub coalesces: u64,
    pub duplicates_trimmed: u64,
}

impl TcpReassembler {
    pub fn new(isn: u32, expected_bytes: usize) -> Self {
        Self {
            base_isn: isn,
            rcv_nxt: isn,
            fin_seq: None,
            fin_delivered: false,
            intervals: BTreeMap::new(),
            pool: SlabPool::new(32),
            delivered: Vec::with_capacity(expected_bytes),
            sack_history: SmallVec::new(),
            op_stamp: 0,
            coalesces: 0,
            duplicates_trimmed: 0,
        }
    }

    #[inline]
    fn key(&self, seq: u32) -> u32 {
        seq.wrapping_sub(self.base_isn)
    }

    pub fn ingest(&mut self, seg: &TcpSegment) {
        if self.fin_delivered {
            return;
        }
        self.op_stamp += 1;

        let mut seg_start = seg.seq;
        let mut data: &[u8] = &seg.payload;

        if seg.fin {
            let end_with_fin = seg_start.wrapping_add(data.len() as u32);
            if self.fin_seq.is_none() {
                self.fin_seq = Some(end_with_fin);
            }
        }

        // Trim against FIN boundary if known
        if let Some(fseq) = self.fin_seq {
            if seq_ge(seg_start, fseq) {
                self.check_fin_delivery();
                return;
            }
            let seg_end = seg_start.wrapping_add(data.len() as u32);
            if seq_gt(seg_end, fseq) {
                let keep = seq_diff(fseq, seg_start) as usize;
                data = &data[..keep];
            }
        }

        if data.is_empty() {
            self.check_fin_delivery();
            return;
        }

        // Trim left portion already before rcv_nxt
        if seq_lt(seg_start, self.rcv_nxt) {
            let seg_end = seg_start.wrapping_add(data.len() as u32);
            if seq_le(seg_end, self.rcv_nxt) {
                self.duplicates_trimmed += data.len() as u64;
                self.check_fin_delivery();
                return;
            }
            let skip = seq_diff(self.rcv_nxt, seg_start) as usize;
            self.duplicates_trimmed += skip as u64;
            data = &data[skip..];
            seg_start = self.rcv_nxt;
        }

        // Fast path: directly at rcv_nxt
        if seg_start == self.rcv_nxt {
            self.delivered.extend_from_slice(data);
            self.rcv_nxt = self.rcv_nxt.wrapping_add(data.len() as u32);
            self.drain_ready_intervals();
            self.refresh_sack_blocks(None);
            self.check_fin_delivery();
            return;
        }

        // Out-of-order path: coalesce with overlapping/adjacent intervals in the RB-tree (BTreeMap)
        self.insert_and_coalesce(seg_start, data);
        self.check_fin_delivery();
    }

    fn drain_ready_intervals(&mut self) {
        while let Some((&first_key, &iv)) = self.intervals.iter().next() {
            if seq_gt(iv.start_seq, self.rcv_nxt) {
                break;
            }
            self.intervals.remove(&first_key);
            if seq_gt(iv.end_seq, self.rcv_nxt) {
                let overlap = seq_diff(self.rcv_nxt, iv.start_seq) as usize;
                let bytes = &self.pool.slice(iv.slab)[overlap..];
                self.delivered.extend_from_slice(bytes);
                self.rcv_nxt = iv.end_seq;
            } else {
                self.duplicates_trimmed += iv.slab.len as u64;
            }
            self.pool.free(iv.slab.id);
        }
    }

    fn insert_and_coalesce(&mut self, seg_start: u32, data: &[u8]) {
        let seg_end = seg_start.wrapping_add(data.len() as u32);
        let mut merged_start = seg_start;
        let mut merged_end = seg_end;

        let mut victims: SmallVec<[u32; 16]> = SmallVec::new();
        let start_key = self.key(seg_start);

        // Find predecessor interval that might overlap or touch seg_start
        if let Some((&pk, &piv)) = self.intervals.range(..=start_key).next_back() {
            if seq_ge(piv.end_seq, seg_start) {
                victims.push(pk);
                if seq_lt(piv.start_seq, merged_start) {
                    merged_start = piv.start_seq;
                }
                if seq_gt(piv.end_seq, merged_end) {
                    merged_end = piv.end_seq;
                }
            }
        }

        // Find all successor intervals overlapping or touching [seg_start, seg_end]
        for (&sk, &siv) in self.intervals.range(start_key..) {
            if seq_gt(siv.start_seq, merged_end) {
                break;
            }
            victims.push(sk);
            if seq_gt(siv.end_seq, merged_end) {
                merged_end = siv.end_seq;
            }
        }

        if victims.is_empty() {
            // Standalone OOO segment: split into SLAB_CAP chunks if huge
            let mut off = 0usize;
            while off < data.len() {
                let take = (data.len() - off).min(SLAB_CAP);
                let s = seg_start.wrapping_add(off as u32);
                let e = s.wrapping_add(take as u32);
                if let Some(handle) = self.pool.alloc_from_slice(&data[off..off + take]) {
                    self.intervals.insert(
                        self.key(s),
                        OooInterval {
                            start_seq: s,
                            end_seq: e,
                            slab: handle,
                            stamp: self.op_stamp,
                        },
                    );
                }
                off += take;
            }
            self.refresh_sack_blocks(Some(SackBlock {
                left: seg_start,
                right: seg_end,
            }));
            return;
        }

        let total_span = seq_diff(merged_end, merged_start) as usize;
        if total_span <= SLAB_CAP {
            // Coalesce all victims + new segment into one contiguous slab via bulk memory.copy
            let dst_id = self.pool.alloc_empty();
            let mut removed_list: SmallVec<[OooInterval; 16]> = SmallVec::new();
            for k in victims {
                if let Some(iv) = self.intervals.remove(&k) {
                    removed_list.push(iv);
                }
            }
            for iv in &removed_list {
                let dst_off = seq_diff(iv.start_seq, merged_start) as usize;
                self.pool
                    .copy_between(dst_id, dst_off, iv.slab.id, 0, iv.slab.len);
                self.pool.free(iv.slab.id);
            }
            let new_off = seq_diff(seg_start, merged_start) as usize;
            self.pool.write_at(dst_id, new_off, data);

            self.intervals.insert(
                self.key(merged_start),
                OooInterval {
                    start_seq: merged_start,
                    end_seq: merged_end,
                    slab: SlabHandle {
                        id: dst_id,
                        len: total_span,
                    },
                    stamp: self.op_stamp,
                },
            );
            self.coalesces += 1;
            self.refresh_sack_blocks(Some(SackBlock {
                left: merged_start,
                right: merged_end,
            }));
        } else {
            // Multi-slab coalescing when merged span exceeds SLAB_CAP
            let mut merged_buf = vec![0u8; total_span];
            for k in victims {
                if let Some(iv) = self.intervals.remove(&k) {
                    let off = seq_diff(iv.start_seq, merged_start) as usize;
                    merged_buf[off..off + iv.slab.len].copy_from_slice(self.pool.slice(iv.slab));
                    self.pool.free(iv.slab.id);
                }
            }
            let new_off = seq_diff(seg_start, merged_start) as usize;
            merged_buf[new_off..new_off + data.len()].copy_from_slice(data);

            let mut off = 0usize;
            while off < total_span {
                let take = (total_span - off).min(SLAB_CAP);
                let s = merged_start.wrapping_add(off as u32);
                let e = s.wrapping_add(take as u32);
                if let Some(handle) = self.pool.alloc_from_slice(&merged_buf[off..off + take]) {
                    self.intervals.insert(
                        self.key(s),
                        OooInterval {
                            start_seq: s,
                            end_seq: e,
                            slab: handle,
                            stamp: self.op_stamp,
                        },
                    );
                }
                off += take;
            }
            self.coalesces += 1;
            self.refresh_sack_blocks(Some(SackBlock {
                left: merged_start,
                right: merged_end,
            }));
        }
    }

    fn refresh_sack_blocks(&mut self, recent: Option<SackBlock>) {
        // Merge adjacent intervals across slab boundaries for RFC 2018 SACK reporting
        let mut coalesced_blocks: SmallVec<[(SackBlock, u64); 16]> = SmallVec::new();
        for &iv in self.intervals.values() {
            if let Some((last, last_stamp)) = coalesced_blocks.last_mut() {
                if last.right == iv.start_seq {
                    last.right = iv.end_seq;
                    if iv.stamp > *last_stamp {
                        *last_stamp = iv.stamp;
                    }
                    continue;
                }
            }
            coalesced_blocks.push((
                SackBlock {
                    left: iv.start_seq,
                    right: iv.end_seq,
                },
                iv.stamp,
            ));
        }

        // Order by most recently touched block first (RFC 2018 §4)
        coalesced_blocks.sort_by(|a, b| b.1.cmp(&a.1));
        self.sack_history.clear();
        if let Some(rec) = recent {
            for (blk, _) in &coalesced_blocks {
                if seq_le(blk.left, rec.left) && seq_ge(blk.right, rec.right) {
                    self.sack_history.push(*blk);
                    break;
                }
            }
        }
        for (blk, _) in coalesced_blocks {
            if self.sack_history.len() >= 4 {
                break;
            }
            if !self.sack_history.contains(&blk) {
                self.sack_history.push(blk);
            }
        }
    }

    fn check_fin_delivery(&mut self) {
        if let Some(fseq) = self.fin_seq {
            if seq_ge(self.rcv_nxt, fseq) && self.intervals.is_empty() {
                self.fin_delivered = true;
            }
        }
    }

    pub fn active_slabs(&self) -> usize {
        self.pool.active_slabs()
    }

    pub fn copy_bytes(&self) -> u64 {
        self.pool.copy_bytes
    }
}
