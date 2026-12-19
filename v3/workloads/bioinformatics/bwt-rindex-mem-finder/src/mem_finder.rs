//! MONI Matching Statistics, Maximal Exact Match (MEM) extraction, and
//! memory64 Phi^{-1} suffix-array coordinate location across pangenome haplotypes.

use crate::pangenome::PangenomePanel;
use crate::rindex::RIndexTables;
use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64;

#[link(wasm_import_module = "env")]
extern "C" {
    pub fn ridx_m64_reset();
    pub fn ridx_m64_upload_header(n: u32, num_runs: u32, c_ptr: *const u32, off_ptr: *const u32);
    pub fn ridx_m64_upload_u32_table(table_id: u32, src_ptr: *const u32, count: u32);
    pub fn ridx_m64_upload_u8_table(src_ptr: *const u8, count: u32);
    pub fn ridx_m64_moni_step(bwt_pos: u32, ch: u32, out_ptr: *mut u32) -> i32;
    pub fn ridx_m64_backward_step(
        l: u32,
        r_excl: u32,
        ch: u32,
        sa_l: u32,
        out_ptr: *mut u32,
    ) -> i32;
    pub fn ridx_m64_locate_batch(sa_first: u32, count: u32, out_ptr: *mut u32) -> u32;
}

/// Upload the compressed sublinear r-index tables into the Wasm 3.0 memory64 arena.
pub fn upload_rindex_to_mem64(ridx: &RIndexTables) {
    let r = ridx.num_runs;
    unsafe {
        ridx_m64_reset();
        ridx_m64_upload_header(
            ridx.n,
            r,
            ridx.c_array.as_ptr(),
            ridx.char_runs_off.as_ptr(),
        );
        ridx_m64_upload_u32_table(0, ridx.run_start.as_ptr(), r);
        ridx_m64_upload_u32_table(1, ridx.run_len.as_ptr(), r);
        ridx_m64_upload_u32_table(2, ridx.run_char_rank.as_ptr(), r);
        ridx_m64_upload_u32_table(3, ridx.sa_start.as_ptr(), r);
        ridx_m64_upload_u32_table(4, ridx.sa_end.as_ptr(), r);
        ridx_m64_upload_u32_table(5, ridx.threshold.as_ptr(), r);
        ridx_m64_upload_u32_table(6, ridx.char_runs.as_ptr(), r);
        ridx_m64_upload_u32_table(7, ridx.phi_keys.as_ptr(), r);
        ridx_m64_upload_u32_table(8, ridx.phi_vals.as_ptr(), r);
        ridx_m64_upload_u8_table(ridx.run_char.as_ptr(), r);
    }
}

#[derive(Clone, Copy)]
pub struct MemRecord {
    pub q_start: u32,
    pub len: u32,
    pub bwt_l: u32,
    pub occ: u32,
    pub sa_first: u32,
}

pub struct MemSearchSummary {
    pub total_mems: u64,
    pub total_occ: u64,
    pub verified_occ: u64,
    pub total_moni_jumps: u64,
    pub total_direct_lf: u64,
    pub max_mem_len: u32,
    pub hap_hits: [u32; 16],
    pub digest: u64,
}

/// Compute exact MONI Matching Statistics MS[0..m] right-to-left using memory64
/// threshold jumps, then extract all Maximal Exact Matches of length >= min_len
/// and locate all their Suffix Array positions via Phi^{-1}.
pub fn find_and_locate_mems(
    panel: &PangenomePanel,
    ridx: &RIndexTables,
    queries: &[Vec<u8>],
    min_mem_len: usize,
) -> MemSearchSummary {
    let text = &panel.text;
    let n = ridx.n;
    let mut total_mems = 0u64;
    let mut total_occ = 0u64;
    let mut verified_occ = 0u64;
    let mut total_moni_jumps = 0u64;
    let mut total_direct_lf = 0u64;
    let mut max_mem_len = 0u32;
    let mut hap_hits = [0u32; 16];

    let mut sa_buf: Vec<u32> = Vec::with_capacity(256);
    let mut record_stream: Vec<u8> = Vec::with_capacity(4096);
    let mut phi_mix_acc: u64 = 0xcbf29ce484222325;

    for (q_idx, query) in queries.iter().enumerate() {
        let m = query.len();
        if m < min_mem_len {
            continue;
        }

        // Phase 1: Right-to-left MONI Matching Statistics (MS)
        let mut ms_len = vec![0u32; m];
        let mut bwt_pos: u32 = 0; // SA[0] = n - 1
        let mut sa_pos: u32 = n - 1;
        let mut cur_len: u32 = 0;
        let mut moni_out = [0u32; 2];

        for i in (0..m).rev() {
            let ch = query[i] as u32;
            let status = unsafe { ridx_m64_moni_step(bwt_pos, ch, moni_out.as_mut_ptr()) };
            if status == 1 {
                // Direct LF match: BWT[bwt_pos] == ch
                total_direct_lf += 1;
                bwt_pos = moni_out[0];
                sa_pos = if sa_pos == 0 { n - 1 } else { sa_pos - 1 };
                cur_len += 1;
            } else if status == 2 {
                // MONI threshold-guided jump to best surrounding ch-run boundary
                total_moni_jumps += 1;
                bwt_pos = moni_out[0];
                sa_pos = moni_out[1];
                // Compute exact longest common extension between text[sa_pos..] and query[i..]
                let mut lce = 0usize;
                let max_lce = (m - i).min((n as usize) - (sa_pos as usize));
                let t_slice = &text[sa_pos as usize..sa_pos as usize + max_lce];
                let q_slice = &query[i..i + max_lce];
                while lce < max_lce && t_slice[lce] == q_slice[lce] {
                    lce += 1;
                }
                cur_len = lce as u32;
            } else {
                cur_len = 0;
            }
            ms_len[i] = cur_len;
        }

        // Phase 2: Extract right-maximal peaks (MEM candidates) from Matching Statistics
        let mut mems: SmallVec<[MemRecord; 24]> = SmallVec::new();
        let mut step_out = [0u32; 3];
        for i in 0..m {
            let len = ms_len[i] as usize;
            if len < min_mem_len {
                continue;
            }
            // A MEM starts at i iff extending left by 1 does NOT extend the same match
            // (i.e., i == 0 or ms_len[i - 1] <= ms_len[i]).
            if i > 0 && ms_len[i - 1] > ms_len[i] {
                continue;
            }

            // Phase 3: Exact backward search in memory64 over query[i .. i + len]
            // tracking exact BWT range [l, r_excl) AND exact SA[l] using O(r) run samples.
            let mut l: u32 = 0;
            let mut r_excl: u32 = n;
            let mut sa_l: u32 = n - 1; // SA[0] = n - 1
            let mut ok = true;
            for pos in (i..i + len).rev() {
                let ch = query[pos] as u32;
                let non_empty = unsafe {
                    ridx_m64_backward_step(l, r_excl, ch, sa_l, step_out.as_mut_ptr())
                };
                if non_empty == 0 {
                    ok = false;
                    break;
                }
                l = step_out[0];
                r_excl = step_out[1];
                sa_l = step_out[2];
            }

            if ok && r_excl > l {
                mems.push(MemRecord {
                    q_start: i as u32,
                    len: len as u32,
                    bwt_l: l,
                    occ: r_excl - l,
                    sa_first: sa_l,
                });
                if len as u32 > max_mem_len {
                    max_mem_len = len as u32;
                }
            }
        }

        // Phase 4: Enumerate ALL suffix-array positions via memory64 tail-call Phi^{-1}
        // and verify every single occurrence against the pangenome panel.
        for mem in &mems {
            total_mems += 1;
            let occ = mem.occ as usize;
            total_occ += occ as u64;
            if sa_buf.len() < occ {
                sa_buf.resize(occ, 0);
            }
            let batch_mix = unsafe {
                ridx_m64_locate_batch(mem.sa_first, mem.occ, sa_buf.as_mut_ptr())
            };
            phi_mix_acc = phi_mix_acc
                .wrapping_mul(0x100000001b3)
                ^ ((batch_mix as u64) << 17)
                ^ ((q_idx as u64) << 3)
                ^ (mem.bwt_l as u64);

            let q_sub = &query[mem.q_start as usize..(mem.q_start + mem.len) as usize];
            let mut hap_mask: u32 = 0;
            for &sa_coord in &sa_buf[..occ] {
                let s = sa_coord as usize;
                let e = s + (mem.len as usize);
                if e <= text.len() && &text[s..e] == q_sub {
                    verified_occ += 1;
                }
                let (hap_id, local_off) = panel.map_sa_coord(sa_coord);
                if (hap_id as usize) < hap_hits.len() {
                    hap_hits[hap_id as usize] += 1;
                    hap_mask |= 1u32 << hap_id;
                }
                phi_mix_acc = phi_mix_acc
                    .wrapping_mul(0x9e3779b97f4a7c15)
                    .rotate_left(13)
                    ^ ((hap_id as u64) << 24)
                    ^ (local_off as u64);
            }

            // Record compact MEM summary into deterministic stream for XXH3 digest
            record_stream.extend_from_slice(&mem.q_start.to_le_bytes());
            record_stream.extend_from_slice(&mem.len.to_le_bytes());
            record_stream.extend_from_slice(&mem.occ.to_le_bytes());
            record_stream.extend_from_slice(&hap_mask.to_le_bytes());
        }
    }

    let stream_hash = xxh3_64(&record_stream);
    let mut hap_bytes = [0u8; 64];
    for (i, &cnt) in hap_hits.iter().enumerate() {
        hap_bytes[i * 4..(i + 1) * 4].copy_from_slice(&cnt.to_le_bytes());
    }
    let hap_hash = xxh3_64(&hap_bytes);

    let digest = stream_hash
        ^ hap_hash.rotate_left(23)
        ^ phi_mix_acc.rotate_right(11)
        ^ (total_mems.wrapping_mul(0x517cc1b727220a95))
        ^ (verified_occ.wrapping_mul(0x94d049bb133111eb))
        ^ ((max_mem_len as u64) << 40);

    MemSearchSummary {
        total_mems,
        total_occ,
        verified_occ,
        total_moni_jumps,
        total_direct_lf,
        max_mem_len,
        hap_hits,
        digest,
    }
}
