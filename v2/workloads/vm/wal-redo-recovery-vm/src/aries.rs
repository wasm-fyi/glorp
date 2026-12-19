use crate::page::{BufferPool, NUM_PAGES, PAGE_HDR_SIZE, PAGE_SIZE};
use crate::wal::{WalKind, WalRecord, WalStream};
use smallvec::SmallVec;
use std::collections::{BTreeMap, BinaryHeap};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum TxStatus {
    Running = 1,
    Aborted = 2,
}

#[derive(Clone, Copy)]
pub struct AttEntry {
    pub status: TxStatus,
    pub last_lsn: u64,
    pub undo_next_lsn: u64,
}

pub struct RecoveryStats {
    pub analyzed_records: u64,
    pub redo_applied: u64,
    pub fpi_restored: u64,
    pub undo_clrs_written: u64,
    pub torn_tail_detected: bool,
}

fn encode_checkpoint_payload(
    att: &BTreeMap<u32, AttEntry>,
    dpt: &BTreeMap<u16, u64>,
) -> Vec<u8> {
    let mut out = Vec::with_capacity(8 + att.len() * 21 + dpt.len() * 10);
    out.extend_from_slice(&(att.len() as u32).to_le_bytes());
    out.extend_from_slice(&(dpt.len() as u32).to_le_bytes());
    for (&tx_id, e) in att {
        out.extend_from_slice(&tx_id.to_le_bytes());
        out.push(e.status as u8);
        out.extend_from_slice(&e.last_lsn.to_le_bytes());
        out.extend_from_slice(&e.undo_next_lsn.to_le_bytes());
    }
    for (&pid, &rec_lsn) in dpt {
        out.extend_from_slice(&pid.to_le_bytes());
        out.extend_from_slice(&rec_lsn.to_le_bytes());
    }
    out
}

fn decode_checkpoint_payload(
    data: &[u8],
    att: &mut BTreeMap<u32, AttEntry>,
    dpt: &mut BTreeMap<u16, u64>,
) {
    if data.len() < 8 {
        return;
    }
    let att_len = u32::from_le_bytes(data[0..4].try_into().unwrap()) as usize;
    let dpt_len = u32::from_le_bytes(data[4..8].try_into().unwrap()) as usize;
    let mut pos = 8usize;
    for _ in 0..att_len {
        if pos + 21 > data.len() {
            break;
        }
        let tx_id = u32::from_le_bytes(data[pos..pos + 4].try_into().unwrap());
        let st = if data[pos + 4] == 2 {
            TxStatus::Aborted
        } else {
            TxStatus::Running
        };
        let last_lsn = u64::from_le_bytes(data[pos + 5..pos + 13].try_into().unwrap());
        let undo_next = u64::from_le_bytes(data[pos + 13..pos + 21].try_into().unwrap());
        att.insert(
            tx_id,
            AttEntry {
                status: st,
                last_lsn,
                undo_next_lsn: undo_next,
            },
        );
        pos += 21;
    }
    for _ in 0..dpt_len {
        if pos + 10 > data.len() {
            break;
        }
        let pid = u16::from_le_bytes(data[pos..pos + 2].try_into().unwrap());
        let rec_lsn = u64::from_le_bytes(data[pos + 2..pos + 10].try_into().unwrap());
        dpt.insert(pid, rec_lsn);
        pos += 10;
    }
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

pub struct CrashScenario {
    pub disk_pool: BufferPool,
    pub oracle_clean_pool: BufferPool,
    pub wal: WalStream,
    pub last_ckpt_offset: usize,
}

// Simulates concurrent OLTP updates, fuzzy checkpointing, mid-flight aborts with CLRs,
// LZ4 full-page images, and a sudden crash leaving stale/dirty disk pages + torn WAL tail.
pub fn generate_crash_scenario(seed: u64) -> CrashScenario {
    let mut rng = seed;
    let mut mem_pool = BufferPool::new(NUM_PAGES);
    let mut disk_pool = mem_pool.clone_pool();
    let mut wal = WalStream::new();

    let mut att: BTreeMap<u32, AttEntry> = BTreeMap::new();
    let mut dpt: BTreeMap<u16, u64> = BTreeMap::new();
    let mut fpi_needed = vec![true; NUM_PAGES];
    let mut slot_lock = vec![0u32; NUM_PAGES * 128]; // strict 2PL per (page, 32-byte slot)
    let mut committed_txs: Vec<u32> = Vec::new();
    let mut last_ckpt_offset = 0usize;

    let num_txs = 48u32;
    // Interleave transactions so some commit, some abort, and the last 6 remain uncommitted losers at crash
    for tx_id in 1..=num_txs {
        let begin_lsn = wal.append(WalRecord {
            lsn: 0,
            prev_lsn: 0,
            undo_next_lsn: 0,
            tx_id,
            kind: WalKind::BeginTx,
            page_id: 0,
            page_offset: 0,
            before_img: SmallVec::new(),
            after_img: Vec::new(),
        });
        att.insert(
            tx_id,
            AttEntry {
                status: TxStatus::Running,
                last_lsn: begin_lsn,
                undo_next_lsn: begin_lsn,
            },
        );
    }

    // Generate 220 interleaved physiological page updates
    for step in 0..220u32 {
        let r = splitmix64(&mut rng);
        let tx_id = ((r % (num_txs as u64)) as u32) + 1;
        if !att.contains_key(&tx_id) {
            continue;
        }

        let pid = ((r >> 12) % (NUM_PAGES as u64)) as u16;
        let slot_idx = ((r >> 20) % 120) as usize;
        let lock_idx = (pid as usize) * 128 + slot_idx;
        if slot_lock[lock_idx] != 0 && slot_lock[lock_idx] != tx_id {
            continue;
        }
        slot_lock[lock_idx] = tx_id;
        let off = (PAGE_HDR_SIZE + slot_idx * 32) as u16;
        let len = 16usize + (((r >> 28) & 1) as usize) * 8;

        // First modification after checkpoint writes an LZ4 Full-Page Image
        if fpi_needed[pid as usize] {
            let prev = att[&tx_id].last_lsn;
            let fpi_lsn = wal.append_fpi(tx_id, prev, pid, &mem_pool.pages[pid as usize].data);
            mem_pool.pages[pid as usize].set_page_lsn(fpi_lsn);
            att.get_mut(&tx_id).unwrap().last_lsn = fpi_lsn;
            att.get_mut(&tx_id).unwrap().undo_next_lsn = fpi_lsn;
            dpt.entry(pid).or_insert(fpi_lsn);
            fpi_needed[pid as usize] = false;
        }

        let mut before = SmallVec::<[u8; 32]>::new();
        before.extend_from_slice(&mem_pool.pages[pid as usize].data[off as usize..off as usize + len]);
        let mut after = Vec::with_capacity(len);
        for b in 0..len {
            let v = splitmix64(&mut rng);
            after.push((v ^ (b as u64)) as u8);
        }

        let prev = att[&tx_id].last_lsn;
        let upd_lsn = wal.append(WalRecord {
            lsn: 0,
            prev_lsn: prev,
            undo_next_lsn: 0,
            tx_id,
            kind: WalKind::UpdatePage,
            page_id: pid,
            page_offset: off,
            before_img: before,
            after_img: after.clone(),
        });
        mem_pool.pages[pid as usize].apply_range(off as usize, &after);
        mem_pool.pages[pid as usize].set_page_lsn(upd_lsn);
        att.get_mut(&tx_id).unwrap().last_lsn = upd_lsn;
        att.get_mut(&tx_id).unwrap().undo_next_lsn = upd_lsn;
        dpt.entry(pid).or_insert(upd_lsn);

        // Commit early transactions, explicitly abort a few mid-run, leave >= 43 as crash losers
        if step == 90 {
            for cid in 1..=20u32 {
                if let Some(e) = att.remove(&cid) {
                    for s in &mut slot_lock {
                        if *s == cid { *s = 0; }
                    }
                    let clsn = wal.append(WalRecord {
                        lsn: 0,
                        prev_lsn: e.last_lsn,
                        undo_next_lsn: 0,
                        tx_id: cid,
                        kind: WalKind::CommitTx,
                        page_id: 0,
                        page_offset: 0,
                        before_img: SmallVec::new(),
                        after_img: Vec::new(),
                    });
                    let _ = wal.append(WalRecord {
                        lsn: 0,
                        prev_lsn: clsn,
                        undo_next_lsn: 0,
                        tx_id: cid,
                        kind: WalKind::EndTx,
                        page_id: 0,
                        page_offset: 0,
                        before_img: SmallVec::new(),
                        after_img: Vec::new(),
                    });
                    committed_txs.push(cid);
                }
            }

            // Fuzzy flush half of dirty pages to disk before checkpoint
            for pidx in (0..NUM_PAGES).step_by(2) {
                disk_pool.pages[pidx].copy_full_from(&mem_pool.pages[pidx].data);
                dpt.remove(&(pidx as u16));
            }

            // Write ARIES fuzzy Checkpoint
            last_ckpt_offset = wal.bytes.len();
            let payload = encode_checkpoint_payload(&att, &dpt);
            let _ = wal.append(WalRecord {
                lsn: 0,
                prev_lsn: 0,
                undo_next_lsn: 0,
                tx_id: 0,
                kind: WalKind::Checkpoint,
                page_id: 0,
                page_offset: 0,
                before_img: SmallVec::new(),
                after_img: payload,
            });
            for f in &mut fpi_needed {
                *f = true;
            }
        } else if step == 145 {
            // Commit tx 21..38; explicitly abort 39..41 (writing partial CLRs? Full undo here)
            for cid in 21..=38u32 {
                if let Some(e) = att.remove(&cid) {
                    for s in &mut slot_lock {
                        if *s == cid { *s = 0; }
                    }
                    let clsn = wal.append(WalRecord {
                        lsn: 0,
                        prev_lsn: e.last_lsn,
                        undo_next_lsn: 0,
                        tx_id: cid,
                        kind: WalKind::CommitTx,
                        page_id: 0,
                        page_offset: 0,
                        before_img: SmallVec::new(),
                        after_img: Vec::new(),
                    });
                    let _ = wal.append(WalRecord {
                        lsn: 0,
                        prev_lsn: clsn,
                        undo_next_lsn: 0,
                        tx_id: cid,
                        kind: WalKind::EndTx,
                        page_id: 0,
                        page_offset: 0,
                        before_img: SmallVec::new(),
                        after_img: Vec::new(),
                    });
                    committed_txs.push(cid);
                }
            }
        }
    }

    // Commit 39..42; leave 43..48 as uncommitted loser transactions (some flushed dirty to disk!)
    for cid in 39..=42u32 {
        if let Some(e) = att.remove(&cid) {
            for s in &mut slot_lock {
                if *s == cid { *s = 0; }
            }
            let clsn = wal.append(WalRecord {
                lsn: 0,
                prev_lsn: e.last_lsn,
                undo_next_lsn: 0,
                tx_id: cid,
                kind: WalKind::CommitTx,
                page_id: 0,
                page_offset: 0,
                before_img: SmallVec::new(),
                after_img: Vec::new(),
            });
            let _ = wal.append(WalRecord {
                lsn: 0,
                prev_lsn: clsn,
                undo_next_lsn: 0,
                tx_id: cid,
                kind: WalKind::EndTx,
                page_id: 0,
                page_offset: 0,
                before_img: SmallVec::new(),
                after_img: Vec::new(),
            });
            committed_txs.push(cid);
        }
    }

    // Simulate STEAL buffer-pool policy: flush some uncommitted loser dirty pages to disk before crash!
    for pidx in (1..NUM_PAGES).step_by(3) {
        disk_pool.pages[pidx].copy_full_from(&mem_pool.pages[pidx].data);
    }

    // Simulate torn/corrupted tail WAL record at crash boundary
    wal.bytes.extend_from_slice(&[0x40, 0x00, 0x00, 0x00, 0xDE, 0xAD, 0xBE, 0xEF, 0x11, 0x22]);

    // Build ground-truth Oracle Clean Pool by replaying ONLY committed transactions in LSN order
    let mut oracle = BufferPool::new(NUM_PAGES);
    let mut committed_set = vec![false; (num_txs as usize) + 1];
    for cid in committed_txs {
        committed_set[cid as usize] = true;
    }
    let mut off = 0usize;
    while let Some((rec, next_off)) = wal.decode_at(off) {
        off = next_off;
        if rec.tx_id > 0 && (rec.tx_id as usize) < committed_set.len() && committed_set[rec.tx_id as usize] {
            if rec.kind == WalKind::UpdatePage {
                oracle.pages[rec.page_id as usize].apply_range(rec.page_offset as usize, &rec.after_img);
            }
        }
    }

    CrashScenario {
        disk_pool,
        oracle_clean_pool: oracle,
        wal,
        last_ckpt_offset,
    }
}

pub fn run_aries_recovery(
    pool: &mut BufferPool,
    wal: &mut WalStream,
    last_ckpt_offset: usize,
) -> RecoveryStats {
    let mut att: BTreeMap<u32, AttEntry> = BTreeMap::new();
    let mut dpt: BTreeMap<u16, u64> = BTreeMap::new();
    let mut stats = RecoveryStats {
        analyzed_records: 0,
        redo_applied: 0,
        fpi_restored: 0,
        undo_clrs_written: 0,
        torn_tail_detected: false,
    };

    // === Phase 1: Analysis Pass (from last Checkpoint forward) ===
    let mut off = last_ckpt_offset;
    while let Some((rec, next_off)) = wal.decode_at(off) {
        stats.analyzed_records += 1;
        off = next_off;
        match rec.kind {
            WalKind::Checkpoint => {
                decode_checkpoint_payload(&rec.after_img, &mut att, &mut dpt);
            }
            WalKind::BeginTx => {
                att.insert(
                    rec.tx_id,
                    AttEntry {
                        status: TxStatus::Running,
                        last_lsn: rec.lsn,
                        undo_next_lsn: rec.lsn,
                    },
                );
            }
            WalKind::UpdatePage | WalKind::FullPageImage | WalKind::Clr => {
                if let Some(e) = att.get_mut(&rec.tx_id) {
                    e.last_lsn = rec.lsn;
                    e.undo_next_lsn = if rec.kind == WalKind::Clr {
                        rec.undo_next_lsn
                    } else {
                        rec.lsn
                    };
                }
                dpt.entry(rec.page_id).or_insert(rec.lsn);
            }
            WalKind::AbortTx => {
                if let Some(e) = att.get_mut(&rec.tx_id) {
                    e.status = TxStatus::Aborted;
                    e.last_lsn = rec.lsn;
                }
            }
            WalKind::CommitTx => {
                if let Some(e) = att.get_mut(&rec.tx_id) {
                    e.last_lsn = rec.lsn;
                }
            }
            WalKind::EndTx => {
                att.remove(&rec.tx_id);
            }
        }
    }
    if off < wal.bytes.len() {
        stats.torn_tail_detected = true;
        // Truncate torn crash tail before appending Undo CLRs
        wal.bytes.truncate(off);
    }

    // === Phase 2: Redo Pass (Repeating History from min(DPT.rec_lsn)) ===
    let redo_lsn = dpt.values().copied().min().unwrap_or(u64::MAX);
    if redo_lsn != u64::MAX {
        if let Some(mut r_off) = wal.lookup_lsn_offset(redo_lsn) {
            while let Some((rec, next_off)) = wal.decode_at(r_off) {
                r_off = next_off;
                match rec.kind {
                    WalKind::FullPageImage => {
                        if let Some(&rec_lsn) = dpt.get(&rec.page_id) {
                            if rec.lsn >= rec_lsn
                                && pool.pages[rec.page_id as usize].page_lsn() < rec.lsn
                            {
                                if let Some(raw_page) = WalStream::decompress_fpi(&rec.after_img) {
                                    if raw_page.len() == PAGE_SIZE {
                                        pool.pages[rec.page_id as usize].copy_full_from(&raw_page);
                                        pool.pages[rec.page_id as usize].set_page_lsn(rec.lsn);
                                        stats.fpi_restored += 1;
                                        stats.redo_applied += 1;
                                    }
                                }
                            }
                        }
                    }
                    WalKind::UpdatePage | WalKind::Clr => {
                        if let Some(&rec_lsn) = dpt.get(&rec.page_id) {
                            if rec.lsn >= rec_lsn
                                && pool.pages[rec.page_id as usize].page_lsn() < rec.lsn
                            {
                                pool.pages[rec.page_id as usize]
                                    .apply_range(rec.page_offset as usize, &rec.after_img);
                                pool.pages[rec.page_id as usize].set_page_lsn(rec.lsn);
                                stats.redo_applied += 1;
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
    }

    // === Phase 3: Undo Pass (Max-Heap over loser transactions' undo_next_lsn) ===
    let mut undo_heap: BinaryHeap<(u64, u32)> = BinaryHeap::new();
    for (&tx_id, entry) in &att {
        if entry.undo_next_lsn > 0 {
            undo_heap.push((entry.undo_next_lsn, tx_id));
        }
    }

    while let Some((lsn, tx_id)) = undo_heap.pop() {
        let Some(rec_off) = wal.lookup_lsn_offset(lsn) else {
            continue;
        };
        let Some((rec, _)) = wal.decode_at(rec_off) else {
            continue;
        };

        match rec.kind {
            WalKind::Clr => {
                if rec.undo_next_lsn > 0 {
                    undo_heap.push((rec.undo_next_lsn, tx_id));
                }
            }
            WalKind::UpdatePage => {
                // Undo physiological change via bulk memory copy and emit CLR
                let before_vec = rec.before_img.to_vec();
                pool.pages[rec.page_id as usize].apply_range(rec.page_offset as usize, &before_vec);
                let prev = att.get(&tx_id).map(|e| e.last_lsn).unwrap_or(lsn);
                let clr_lsn = wal.append(WalRecord {
                    lsn: 0,
                    prev_lsn: prev,
                    undo_next_lsn: rec.prev_lsn,
                    tx_id,
                    kind: WalKind::Clr,
                    page_id: rec.page_id,
                    page_offset: rec.page_offset,
                    before_img: SmallVec::new(),
                    after_img: before_vec,
                });
                pool.pages[rec.page_id as usize].set_page_lsn(clr_lsn);
                if let Some(e) = att.get_mut(&tx_id) {
                    e.last_lsn = clr_lsn;
                }
                stats.undo_clrs_written += 1;

                if rec.prev_lsn > 0 {
                    undo_heap.push((rec.prev_lsn, tx_id));
                }
            }
            WalKind::FullPageImage => {
                if rec.prev_lsn > 0 {
                    undo_heap.push((rec.prev_lsn, tx_id));
                }
            }
            WalKind::BeginTx => {
                let prev = att.get(&tx_id).map(|e| e.last_lsn).unwrap_or(lsn);
                let _ = wal.append(WalRecord {
                    lsn: 0,
                    prev_lsn: prev,
                    undo_next_lsn: 0,
                    tx_id,
                    kind: WalKind::EndTx,
                    page_id: 0,
                    page_offset: 0,
                    before_img: SmallVec::new(),
                    after_img: Vec::new(),
                });
                att.remove(&tx_id);
            }
            _ => {
                if rec.prev_lsn > 0 {
                    undo_heap.push((rec.prev_lsn, tx_id));
                }
            }
        }
    }

    stats
}
