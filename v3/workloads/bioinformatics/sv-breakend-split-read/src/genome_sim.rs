use smallvec::SmallVec;

pub const NUM_CHROMS: usize = 3;
pub const CHROM_LEN: usize = 4200;
pub const READ_LEN: usize = 100;

#[derive(Clone, Copy)]
pub struct CigarOp {
    pub len: u16,
    pub op: u8, // b'M', b'S'
}

pub struct PairedRead {
    pub chr1: i32,
    pub pos1: i32,
    pub strand1: i32, // 0='+', 1='-'
    pub seq1: [u8; READ_LEN],
    pub cigar1: SmallVec<[CigarOp; 4]>,

    pub chr2: i32,
    pub pos2: i32,
    pub strand2: i32,
    pub seq2: [u8; READ_LEN],
    pub cigar2: SmallVec<[CigarOp; 4]>,

    pub mapq: i32,
}

pub struct SvDataset {
    pub ref_chroms: Vec<Vec<u8>>,
    pub pairs: Vec<PairedRead>,
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E3779B97F4A7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
    z ^ (z >> 31)
}

#[inline]
pub fn comp_base(b: u8) -> u8 {
    match b {
        b'A' => b'T',
        b'T' => b'A',
        b'C' => b'G',
        b'G' => b'C',
        _ => b'N',
    }
}

pub fn revcomp(seq: &[u8]) -> Vec<u8> {
    seq.iter().rev().map(|&b| comp_base(b)).collect()
}

fn extract_slice(chrom: &[u8], start: usize, len: usize, rev: bool) -> [u8; READ_LEN] {
    let mut out = [b'A'; READ_LEN];
    for i in 0..len.min(READ_LEN) {
        let p = (start + i).min(chrom.len() - 1);
        out[i] = chrom[p];
    }
    if rev {
        let mut rc = [b'A'; READ_LEN];
        for i in 0..READ_LEN {
            rc[i] = comp_base(out[READ_LEN - 1 - i]);
        }
        return rc;
    }
    out
}

pub fn synthesize_sv_dataset(seed: u64) -> SvDataset {
    let mut rng = seed;
    let bases = [b'A', b'C', b'G', b'T'];

    let mut ref_chroms = Vec::with_capacity(NUM_CHROMS);
    for _c in 0..NUM_CHROMS {
        let mut ch = Vec::with_capacity(CHROM_LEN);
        for _p in 0..CHROM_LEN {
            ch.push(bases[(splitmix64(&mut rng) & 3) as usize]);
        }
        ref_chroms.push(ch);
    }

    // Plant exact junction microhomologies on the reference genome:
    // 1) DEL chr1: [1100, 1750) -> 3 bp MH: ref1[1100..1103] == ref1[1750..1753]
    for k in 0..3 {
        ref_chroms[0][1750 + k] = ref_chroms[0][1100 + k];
    }
    // 2) DUP chr1: [2500, 3050) tandem -> junction (3050 -> 2500), 2 bp MH: ref1[3048..3050] == ref1[2498..2500]
    for k in 0..2 {
        ref_chroms[0][3048 + k] = ref_chroms[0][2498 + k];
    }
    // 3) INV chr2: [1400, 2100) -> left junction joins ref2[1399] with revcomp(ref2[2099]), 4 bp MH
    for k in 0..4 {
        ref_chroms[1][2100 - 1 - k] = comp_base(ref_chroms[1][1400 + k]);
    }
    // 4) BND chr2:3200 -> chr3:1600 -> 3 bp MH: ref2[3200..3203] == ref3[1600..1603]
    for k in 0..3 {
        ref_chroms[2][1600 + k] = ref_chroms[1][3200 + k];
    }

    let mut pairs = Vec::new();

    // A. Background concordant paired-end reads across all 3 chromosomes
    for i in 0..260 {
        let chr = (i % NUM_CHROMS) as i32;
        let isize = 310 + (splitmix64(&mut rng) % 65) as i32; // mean ~342, std ~19
        let pos1 = 80 + (splitmix64(&mut rng) % (CHROM_LEN as u64 - 600)) as i32;
        let pos2 = pos1 + isize - READ_LEN as i32;
        let seq1 = extract_slice(&ref_chroms[chr as usize], pos1 as usize, READ_LEN, false);
        let seq2 = extract_slice(&ref_chroms[chr as usize], pos2 as usize, READ_LEN, true);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });

        pairs.push(PairedRead {
            chr1: chr, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: chr, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 60,
        });
    }

    // B. Discordant PE + Split-Read evidence for DEL (chr1: 1100..1750)
    // Sample contig around DEL joins ref1[..1100] directly to ref1[1750..]
    for i in 0..16 {
        let shift = (i * 11) as i32;
        let pos1 = 910 + shift;
        let pos2 = 1780 + shift;
        let seq1 = extract_slice(&ref_chroms[0], pos1 as usize, READ_LEN, false);
        let seq2 = extract_slice(&ref_chroms[0], pos2 as usize, READ_LEN, true);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 0, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 0, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 58,
        });
    }
    // Split reads spanning DEL junction (62M38S anchored left of 1100, clip aligns at 1750)
    for i in 0..8 {
        let m_len = 56 + (i % 4) * 4;
        let s_len = READ_LEN - m_len;
        let pos1 = 1100 - m_len as i32;
        let mut seq1 = [b'A'; READ_LEN];
        seq1[..m_len].copy_from_slice(&ref_chroms[0][pos1 as usize..1100]);
        seq1[m_len..].copy_from_slice(&ref_chroms[0][1750..1750 + s_len]);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: m_len as u16, op: b'M' });
        c1.push(CigarOp { len: s_len as u16, op: b'S' });

        let pos2 = 1860 + (i as i32 * 7);
        let seq2 = extract_slice(&ref_chroms[0], pos2 as usize, READ_LEN, true);
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });

        pairs.push(PairedRead {
            chr1: 0, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 0, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 60,
        });
    }

    // C. Discordant PE + Split-Read evidence for Tandem DUP (chr1: 2500..3050)
    // Outward -+ pairs: mate1 on '-' near 2500, mate2 on '+' near 3050
    for i in 0..14 {
        let shift = (i * 9) as i32;
        let pos1 = 2510 + shift;
        let pos2 = 2890 + shift;
        let seq1 = extract_slice(&ref_chroms[0], pos1 as usize, READ_LEN, true);
        let seq2 = extract_slice(&ref_chroms[0], pos2 as usize, READ_LEN, false);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 0, pos1, strand1: 1, seq1, cigar1: c1,
            chr2: 0, pos2, strand2: 0, seq2, cigar2: c2,
            mapq: 56,
        });
    }
    // Split reads spanning DUP junction (3050 -> 2500): 60M40S anchored ending at 3050, clip aligns at 2500
    for i in 0..6 {
        let m_len = 58 + (i % 3) * 4;
        let s_len = READ_LEN - m_len;
        let pos1 = 3050 - m_len as i32;
        let mut seq1 = [b'A'; READ_LEN];
        seq1[..m_len].copy_from_slice(&ref_chroms[0][pos1 as usize..3050]);
        seq1[m_len..].copy_from_slice(&ref_chroms[0][2500..2500 + s_len]);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: m_len as u16, op: b'M' });
        c1.push(CigarOp { len: s_len as u16, op: b'S' });

        let pos2 = 2610 + (i as i32 * 8);
        let seq2 = extract_slice(&ref_chroms[0], pos2 as usize, READ_LEN, true);
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 0, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 0, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 60,
        });
    }

    // D. Discordant PE + Split-Read evidence for INV (chr2: 1400..2100)
    // Same-strand ++ pairs spanning left junction
    for i in 0..14 {
        let shift = (i * 10) as i32;
        let pos1 = 1220 + shift;
        let pos2 = 1940 + shift;
        let seq1 = extract_slice(&ref_chroms[1], pos1 as usize, READ_LEN, false);
        let seq2 = extract_slice(&ref_chroms[1], pos2 as usize, READ_LEN, false);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 1, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 1, pos2, strand2: 0, seq2, cigar2: c2,
            mapq: 55,
        });
    }
    // Split reads spanning INV junction (ref2[..1400] + revcomp(ref2[2100-s_len..2100]))
    for i in 0..6 {
        let m_len = 60 + (i % 3) * 4;
        let s_len = READ_LEN - m_len;
        let pos1 = 1400 - m_len as i32;
        let mut seq1 = [b'A'; READ_LEN];
        seq1[..m_len].copy_from_slice(&ref_chroms[1][pos1 as usize..1400]);
        let inv_tail = revcomp(&ref_chroms[1][2100 - s_len..2100]);
        seq1[m_len..].copy_from_slice(&inv_tail);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: m_len as u16, op: b'M' });
        c1.push(CigarOp { len: s_len as u16, op: b'S' });

        let pos2 = 1960 + (i as i32 * 6);
        let seq2 = extract_slice(&ref_chroms[1], pos2 as usize, READ_LEN, false);
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 1, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 1, pos2, strand2: 0, seq2, cigar2: c2,
            mapq: 60,
        });
    }

    // E. Discordant PE + Split-Read evidence for inter-chromosomal BND (chr2:3200 -> chr3:1600)
    for i in 0..14 {
        let shift = (i * 9) as i32;
        let pos1 = 3030 + shift;
        let pos2 = 1640 + shift;
        let seq1 = extract_slice(&ref_chroms[1], pos1 as usize, READ_LEN, false);
        let seq2 = extract_slice(&ref_chroms[2], pos2 as usize, READ_LEN, true);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 1, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 2, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 59,
        });
    }
    for i in 0..6 {
        let m_len = 62 + (i % 3) * 4;
        let s_len = READ_LEN - m_len;
        let pos1 = 3200 - m_len as i32;
        let mut seq1 = [b'A'; READ_LEN];
        seq1[..m_len].copy_from_slice(&ref_chroms[1][pos1 as usize..3200]);
        seq1[m_len..].copy_from_slice(&ref_chroms[2][1600..1600 + s_len]);
        let mut c1 = SmallVec::new();
        c1.push(CigarOp { len: m_len as u16, op: b'M' });
        c1.push(CigarOp { len: s_len as u16, op: b'S' });

        let pos2 = 1690 + (i as i32 * 5);
        let seq2 = extract_slice(&ref_chroms[2], pos2 as usize, READ_LEN, true);
        let mut c2 = SmallVec::new();
        c2.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 1, pos1, strand1: 0, seq1, cigar1: c1,
            chr2: 2, pos2, strand2: 1, seq2, cigar2: c2,
            mapq: 60,
        });
    }

    // F. Low-MAPQ & negative-coordinate decoy pairs to trigger Wasm 3.0 exception paths
    for i in 0..6 {
        let seq = extract_slice(&ref_chroms[0], 200, READ_LEN, false);
        let mut c = SmallVec::new();
        c.push(CigarOp { len: READ_LEN as u16, op: b'M' });
        pairs.push(PairedRead {
            chr1: 0,
            pos1: if i < 4 { 200 + i * 20 } else { -15 },
            strand1: 0,
            seq1: seq,
            cigar1: c.clone(),
            chr2: 0,
            pos2: 500,
            strand2: 1,
            seq2: seq,
            cigar2: c,
            mapq: if i < 4 { 8 } else { 40 },
        });
    }

    SvDataset { ref_chroms, pairs }
}
