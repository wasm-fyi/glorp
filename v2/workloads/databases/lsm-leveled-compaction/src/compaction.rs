use crate::manifest::{CompactionJob, VersionSet, TARGET_SST_RAW_BYTES};
use crate::sst::{simd_cmp_key16, EntryType, InternalEntry, Key16, SstFile};
use core::cmp::Ordering;
use smallvec::SmallVec;
use std::collections::BinaryHeap;

struct MergeCursor {
    entries: Vec<InternalEntry>,
    pos: usize,
}

struct HeapItem {
    key: Key16,
    seq: u64,
    cursor_idx: usize,
}

impl PartialEq for HeapItem {
    fn eq(&self, other: &Self) -> bool {
        self.key == other.key && self.seq == other.seq && self.cursor_idx == other.cursor_idx
    }
}
impl Eq for HeapItem {}

impl Ord for HeapItem {
    fn cmp(&self, other: &Self) -> Ordering {
        // Min-heap on (key ASC, seq DESC)
        match simd_cmp_key16(&other.key, &self.key) {
            Ordering::Equal => self.seq.cmp(&other.seq),
            ord => ord,
        }
    }
}

impl PartialOrd for HeapItem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

fn apply_merge_add(base: Option<&[u8]>, deltas: &[SmallVec<[u8; 24]>]) -> SmallVec<[u8; 24]> {
    let mut sum = match base {
        Some(b) if b.len() >= 8 => i64::from_le_bytes(b[0..8].try_into().unwrap()),
        _ => 0i64,
    };
    for d in deltas {
        if d.len() >= 8 {
            sum = sum.wrapping_add(i64::from_le_bytes(d[0..8].try_into().unwrap()));
        }
    }
    let mut out = SmallVec::new();
    out.extend_from_slice(&sum.to_le_bytes());
    if let Some(b) = base {
        if b.len() > 8 {
            out.extend_from_slice(&b[8..]);
        }
    }
    out
}

pub fn execute_compaction(vs: &mut VersionSet, job: CompactionJob) {
    vs.compactions_run += 1;

    if job.trivial_move {
        vs.trivial_moves += 1;
        let idx = job.input_l[0];
        let mut f = vs.levels[job.level].remove(idx);
        f.level = job.target_level;
        vs.levels[job.target_level].push(f);
        vs.levels[job.target_level]
            .sort_by(|a, b| simd_cmp_key16(&a.min_key, &b.min_key));
        return;
    }

    // Remove input files from both levels in descending index order
    let mut l_indices = job.input_l.clone();
    l_indices.sort_unstable_by(|a, b| b.cmp(a));
    let mut inputs: Vec<SstFile> = Vec::new();
    for idx in l_indices {
        inputs.push(vs.levels[job.level].remove(idx));
    }
    let mut next_indices = job.input_next.clone();
    next_indices.sort_unstable_by(|a, b| b.cmp(a));
    for idx in next_indices {
        inputs.push(vs.levels[job.target_level].remove(idx));
    }

    let mut min_k = inputs[0].min_key;
    let mut max_k = inputs[0].max_key;
    let mut cursors: Vec<MergeCursor> = Vec::with_capacity(inputs.len());
    for f in &inputs {
        vs.bytes_read += f.raw_bytes as u64;
        if simd_cmp_key16(&f.min_key, &min_k) == Ordering::Less {
            min_k = f.min_key;
        }
        if simd_cmp_key16(&f.max_key, &max_k) == Ordering::Greater {
            max_k = f.max_key;
        }
        let entries = f.decode_all();
        cursors.push(MergeCursor { entries, pos: 0 });
    }

    let bottommost = vs.is_bottommost_for_range(job.target_level, &min_k, &max_k);

    let mut heap = BinaryHeap::new();
    for (ci, c) in cursors.iter().enumerate() {
        if !c.entries.is_empty() {
            let e = &c.entries[0];
            heap.push(HeapItem {
                key: e.key,
                seq: e.seq,
                cursor_idx: ci,
            });
        }
    }

    let mut merged: Vec<InternalEntry> = Vec::new();
    let mut current_key: Option<Key16> = None;
    let mut key_resolved = false;
    let mut pending_merges: Vec<SmallVec<[u8; 24]>> = Vec::new();
    let mut pending_top_seq: u64 = 0;

    let flush_pending_merges = |key_opt: Option<Key16>,
                                resolved: bool,
                                top_seq: u64,
                                merges: &mut Vec<SmallVec<[u8; 24]>>,
                                out: &mut Vec<InternalEntry>| {
        if let Some(k) = key_opt {
            if !resolved && !merges.is_empty() {
                if bottommost {
                    let val = apply_merge_add(None, merges);
                    out.push(InternalEntry {
                        key: k,
                        seq: top_seq,
                        typ: EntryType::Put,
                        val,
                    });
                } else {
                    // Collapse multiple MergeAdd deltas into a single MergeAdd when non-bottommost
                    let val = apply_merge_add(None, merges);
                    out.push(InternalEntry {
                        key: k,
                        seq: top_seq,
                        typ: EntryType::MergeAdd,
                        val,
                    });
                }
            }
        }
        merges.clear();
    };

    while let Some(item) = heap.pop() {
        let ci = item.cursor_idx;
        let entry = cursors[ci].entries[cursors[ci].pos].clone();
        cursors[ci].pos += 1;
        if cursors[ci].pos < cursors[ci].entries.len() {
            let nxt = &cursors[ci].entries[cursors[ci].pos];
            heap.push(HeapItem {
                key: nxt.key,
                seq: nxt.seq,
                cursor_idx: ci,
            });
        }

        let is_new_key = match current_key {
            Some(ref k) => simd_cmp_key16(k, &entry.key) != Ordering::Equal,
            None => true,
        };
        if is_new_key {
            flush_pending_merges(
                current_key,
                key_resolved,
                pending_top_seq,
                &mut pending_merges,
                &mut merged,
            );
            current_key = Some(entry.key);
            key_resolved = false;
            pending_top_seq = entry.seq;
        }

        if key_resolved {
            continue;
        }

        match entry.typ {
            EntryType::Put => {
                if pending_merges.is_empty() {
                    merged.push(entry);
                } else {
                    let val = apply_merge_add(Some(&entry.val), &pending_merges);
                    merged.push(InternalEntry {
                        key: entry.key,
                        seq: pending_top_seq,
                        typ: EntryType::Put,
                        val,
                    });
                    pending_merges.clear();
                }
                key_resolved = true;
            }
            EntryType::Tombstone => {
                if !pending_merges.is_empty() {
                    let val = apply_merge_add(None, &pending_merges);
                    merged.push(InternalEntry {
                        key: entry.key,
                        seq: pending_top_seq,
                        typ: EntryType::Put,
                        val,
                    });
                    pending_merges.clear();
                } else if !bottommost {
                    merged.push(entry);
                } else {
                    vs.tombstones_dropped += 1;
                }
                key_resolved = true;
            }
            EntryType::MergeAdd => {
                if pending_merges.is_empty() {
                    pending_top_seq = entry.seq;
                }
                pending_merges.push(entry.val);
            }
        }
    }
    flush_pending_merges(
        current_key,
        key_resolved,
        pending_top_seq,
        &mut pending_merges,
        &mut merged,
    );

    // Split merged stream into output SSTables respecting target size and grandparent boundaries
    let mut gp_idx = 0usize;
    let mut start = 0usize;
    let mut cur_bytes = 0usize;

    for i in 0..merged.len() {
        cur_bytes += 27 + merged[i].val.len();
        let hit_gp_bound = if gp_idx < job.grandparent_bounds.len() {
            if simd_cmp_key16(&merged[i].key, &job.grandparent_bounds[gp_idx]) != Ordering::Less {
                gp_idx += 1;
                cur_bytes >= TARGET_SST_RAW_BYTES / 2
            } else {
                false
            }
        } else {
            false
        };

        if cur_bytes >= TARGET_SST_RAW_BYTES || hit_gp_bound || i + 1 == merged.len() {
            let fid = vs.alloc_file_id();
            let sst = SstFile::build_from_sorted(fid, job.target_level, &merged[start..=i]);
            vs.bytes_written += sst.raw_bytes as u64;
            vs.levels[job.target_level].push(sst);
            start = i + 1;
            cur_bytes = 0;
        }
    }

    vs.levels[job.target_level].sort_by(|a, b| simd_cmp_key16(&a.min_key, &b.min_key));
}
