use crate::genome_sim::{comp_base, revcomp, PairedRead, SvDataset, CHROM_LEN, READ_LEN};

extern "C" {
    fn sv_classify_pair_guard(
        chr1: i32,
        pos1: i32,
        st1: i32,
        chr2: i32,
        pos2: i32,
        st2: i32,
        mapq: i32,
        isize_max: i32,
    ) -> i64;
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum SvType {
    Del = 1,
    Dup = 2,
    Inv = 3,
    Bnd = 4,
}

pub struct DiscordantObs {
    pub sv_type: SvType,
    pub chr1: i32,
    pub bp1_est: i32,
    pub chr2: i32,
    pub bp2_est: i32,
}

pub struct SvCall {
    pub sv_type: SvType,
    pub chr1: i32,
    pub bp1: i32,
    pub chr2: i32,
    pub bp2: i32,
    pub pe_support: u32,
    pub sr_support: u32,
    pub mh_len: u32,
    pub qual_score: i32,
}

pub struct SvCallSummary {
    pub calls: Vec<SvCall>,
    pub low_mapq_exns: u32,
    pub bad_coord_exns: u32,
    pub concordant_pairs: u32,
    pub discordant_pairs: u32,
    pub isize_mean: i32,
    pub isize_cutoff: i32,
}

fn estimate_insert_size(pairs: &[PairedRead]) -> (i32, i32) {
    let mut sum: i64 = 0;
    let mut sum2: i64 = 0;
    let mut cnt: i64 = 0;
    for p in pairs {
        if p.mapq >= 20 && p.pos1 >= 0 && p.pos2 >= 0 && p.chr1 == p.chr2 && p.strand1 == 0 && p.strand2 == 1 {
            let span = p.pos2 + READ_LEN as i32 - p.pos1;
            if span > 100 && span < 600 {
                sum += span as i64;
                sum2 += (span as i64) * (span as i64);
                cnt += 1;
            }
        }
    }
    if cnt < 2 {
        return (340, 480);
    }
    let mean = (sum / cnt) as i32;
    let var = ((sum2 / cnt) - (mean as i64) * (mean as i64)).max(100);
    let mut std = 1i32;
    while (std as i64) * (std as i64) < var {
        std += 1;
    }
    (mean, mean + 4 * std + 40)
}

fn align_clip_to_window(
    clip: &[u8],
    ref_seq: &[u8],
    win_start: usize,
    win_end: usize,
    check_revcomp: bool,
) -> Option<(i32, usize)> {
    let clen = clip.len();
    if clen < 18 || win_end <= win_start + clen {
        return None;
    }
    let query_rc = if check_revcomp { Some(revcomp(clip)) } else { None };
    let mut best_pos = None;
    let mut best_mm = 3usize; // allow up to 2 mismatches

    // Forward match (for DEL/DUP/BND): clip starts at breakend position `p`
    for p in win_start..=(win_end - clen) {
        let mut mm = 0usize;
        for k in 0..clen {
            if clip[k] != ref_seq[p + k] {
                mm += 1;
                if mm >= best_mm {
                    break;
                }
            }
        }
        if mm < best_mm {
            best_mm = mm;
            best_pos = Some((p as i32, mm));
        }
    }

    // Reverse-complement match (for INV): inverted segment ends at `p + clen`
    if let Some(rc) = query_rc {
        for p in win_start..=(win_end - clen) {
            let mut mm = 0usize;
            for k in 0..clen {
                if rc[k] != ref_seq[p + k] {
                    mm += 1;
                    if mm >= best_mm {
                        break;
                    }
                }
            }
            if mm < best_mm {
                best_mm = mm;
                best_pos = Some(((p + clen) as i32, mm));
            }
        }
    }

    best_pos
}

fn compute_microhomology(
    ref1: &[u8],
    bp1: usize,
    ref2: &[u8],
    bp2: usize,
    is_inv: bool,
) -> u32 {
    let mut mh = 0u32;
    if !is_inv {
        // Check forward homology right of bp1 vs right of bp2, and left of bp1 vs left of bp2
        for k in 0..16 {
            if bp1 + k < ref1.len() && bp2 + k < ref2.len() && ref1[bp1 + k] == ref2[bp2 + k] {
                mh += 1;
            } else {
                break;
            }
        }
        for k in 1..=16 {
            if bp1 >= k && bp2 >= k && ref1[bp1 - k] == ref2[bp2 - k] {
                mh += 1;
            } else {
                break;
            }
        }
    } else {
        // INV left junction joins ref1[bp1-1] with revcomp(ref2[bp2-1])
        for k in 0..16 {
            if bp1 + k < ref1.len() && bp2 > k && ref1[bp1 + k] == comp_base(ref2[bp2 - 1 - k]) {
                mh += 1;
            } else {
                break;
            }
        }
    }
    mh
}

pub fn call_structural_variants(ds: &SvDataset) -> SvCallSummary {
    let (isize_mean, isize_cutoff) = estimate_insert_size(&ds.pairs);
    let mut low_mapq_exns = 0u32;
    let mut bad_coord_exns = 0u32;
    let mut concordant_pairs = 0u32;
    let mut disc: Vec<DiscordantObs> = Vec::new();

    for p in ds.pairs.iter() {
        let packed = unsafe {
            sv_classify_pair_guard(
                p.chr1,
                p.pos1,
                p.strand1,
                p.chr2,
                p.pos2,
                p.strand2,
                p.mapq,
                isize_cutoff,
            )
        } as u64;
        let code = (packed & 0xFF) as u32;
        if code == 255 {
            low_mapq_exns += 1;
            continue;
        } else if code == 254 {
            bad_coord_exns += 1;
            continue;
        } else if code == 0 {
            concordant_pairs += 1;
            continue;
        }

        let sv_type = match code {
            1 => SvType::Del,
            2 => SvType::Dup,
            3 => SvType::Inv,
            _ => SvType::Bnd,
        };

        let (bp1_est, bp2_est) = match sv_type {
            SvType::Del => (p.pos1 + READ_LEN as i32, p.pos2),
            SvType::Dup => (p.pos2 + READ_LEN as i32, p.pos1),
            SvType::Inv => (p.pos1 + READ_LEN as i32, p.pos2 + READ_LEN as i32),
            SvType::Bnd => (p.pos1 + READ_LEN as i32, p.pos2),
        };

        disc.push(DiscordantObs {
            sv_type,
            chr1: p.chr1,
            bp1_est,
            chr2: p.chr2,
            bp2_est,
        });
    }

    let discordant_pairs = disc.len() as u32;

    // Sort discordant observations by (sv_type, chr1, chr2, bp1_est) for sweep clustering
    disc.sort_by_key(|d| (d.sv_type as u8, d.chr1, d.chr2, d.bp1_est, d.bp2_est));

    let mut used = vec![false; disc.len()];
    let mut calls = Vec::new();
    let cluster_win = 420i32;

    for i in 0..disc.len() {
        if used[i] {
            continue;
        }
        used[i] = true;
        let seed = &disc[i];
        let mut sum_bp1: i64 = seed.bp1_est as i64;
        let mut sum_bp2: i64 = seed.bp2_est as i64;
        let mut pe_cnt: u32 = 1;

        for j in (i + 1)..disc.len() {
            if used[j] {
                continue;
            }
            let cand = &disc[j];
            if cand.sv_type != seed.sv_type || cand.chr1 != seed.chr1 || cand.chr2 != seed.chr2 {
                continue;
            }
            if (cand.bp1_est - seed.bp1_est).abs() <= cluster_win
                && (cand.bp2_est - seed.bp2_est).abs() <= cluster_win
            {
                used[j] = true;
                sum_bp1 += cand.bp1_est as i64;
                sum_bp2 += cand.bp2_est as i64;
                pe_cnt += 1;
            }
        }

        if pe_cnt < 4 {
            continue;
        }

        let mean_bp1 = (sum_bp1 / pe_cnt as i64) as i32;
        let mean_bp2 = (sum_bp2 / pe_cnt as i64) as i32;

        // Refine exact 1-bp breakpoints using soft-clipped split reads near mean_bp1
        let mut sr_cnt = 0u32;
        let mut exact_bp1_sum: i64 = 0;
        let mut exact_bp2_sum: i64 = 0;
        let w2_start = (mean_bp2 - 260).max(0) as usize;
        let w2_end = (mean_bp2 + 260).min(CHROM_LEN as i32) as usize;
        let is_inv = seed.sv_type == SvType::Inv;

        // Check both read1 and read2 for soft-clipped split-read evidence near mean_bp1
        for p in &ds.pairs {
            let mates = [
                (p.chr1, p.pos1, &p.seq1, &p.cigar1),
                (p.chr2, p.pos2, &p.seq2, &p.cigar2),
            ];
            for (m_chr, m_pos, m_seq, m_cig) in mates {
                if m_chr != seed.chr1 || m_cig.len() != 2 {
                    continue;
                }
                if m_cig[0].op == b'M' && m_cig[1].op == b'S' {
                    let m_len = m_cig[0].len as i32;
                    let s_len = m_cig[1].len as usize;
                    let cand_bp1 = m_pos + m_len;
                    if (cand_bp1 - mean_bp1).abs() <= 300 && s_len >= 18 {
                        let clip = &m_seq[m_len as usize..m_len as usize + s_len];
                        if let Some((bp2_hit, _mm)) = align_clip_to_window(
                            clip,
                            &ds.ref_chroms[seed.chr2 as usize],
                            w2_start,
                            w2_end,
                            is_inv,
                        ) {
                            sr_cnt += 1;
                            exact_bp1_sum += cand_bp1 as i64;
                            exact_bp2_sum += bp2_hit as i64;
                        }
                    }
                }
            }
        }

        let final_bp1 = if sr_cnt > 0 {
            (exact_bp1_sum / sr_cnt as i64) as i32
        } else {
            mean_bp1
        };
        let final_bp2 = if sr_cnt > 0 {
            (exact_bp2_sum / sr_cnt as i64) as i32
        } else {
            mean_bp2
        };

        let mh_len = compute_microhomology(
            &ds.ref_chroms[seed.chr1 as usize],
            final_bp1.max(0) as usize,
            &ds.ref_chroms[seed.chr2 as usize],
            final_bp2.max(0) as usize,
            is_inv,
        );

        let qual_score = (pe_cnt as i32) * 12 + (sr_cnt as i32) * 28 + (mh_len as i32) * 3;
        calls.push(SvCall {
            sv_type: seed.sv_type,
            chr1: seed.chr1,
            bp1: final_bp1,
            chr2: seed.chr2,
            bp2: final_bp2,
            pe_support: pe_cnt,
            sr_support: sr_cnt,
            mh_len,
            qual_score,
        });
    }

    SvCallSummary {
        calls,
        low_mapq_exns,
        bad_coord_exns,
        concordant_pairs,
        discordant_pairs,
        isize_mean,
        isize_cutoff,
    }
}
