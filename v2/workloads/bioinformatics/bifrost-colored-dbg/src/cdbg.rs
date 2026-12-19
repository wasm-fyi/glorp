use crate::kmer::*;
use crate::pangenome::{PanGenomeDataset, NUM_STRAINS};
use hashbrown::HashMap;
use roaring::RoaringBitmap;

#[derive(Clone, Copy, Default)]
struct KmerNode {
    color: u64,
    out_fwd: u8,
    out_rev: u8,
    visited: bool,
}

/// Run-length encoded color segment along a unitig: `(num_kmers, color_bitset)`.
#[derive(Clone, Copy, Debug)]
pub struct ColorRun {
    pub count: u32,
    pub color: u64,
}

/// A maximal compacted non-branching unitig in the colored De Bruijn graph.
pub struct Unitig {
    pub id: u32,
    /// 2-bit DNA sequence (length >= K)
    pub seq: Vec<u8>,
    /// Per-k-mer 64-bit strain-color bitsets (length = seq.len() - K + 1)
    pub colors: Vec<u64>,
    /// Run-length compressed color bitsets along the unitig
    pub rle_colors: Vec<ColorRun>,
    /// Bitwise OR of all k-mer colors in this unitig
    pub union_color: u64,
    /// Bitwise AND of all k-mer colors in this unitig
    pub inter_color: u64,
    pub is_circular: bool,
}

/// Reference from a canonical m-mer minimizer to a k-mer position inside a unitig.
#[derive(Clone, Copy, Debug)]
pub struct MinimizerEntry {
    pub unitig_id: u32,
    pub kmer_offset: u32,
}

/// Bifrost-style Colored Compacted De Bruijn Graph with Minimizer Index & Roaring Strain Index.
pub struct ColoredDBG {
    pub unitigs: Vec<Unitig>,
    pub minimizer_index: HashMap<u64, Vec<MinimizerEntry>, Xxh3BuildHasher>,
    pub strain_unitigs: Vec<RoaringBitmap>,
    pub total_kmers: usize,
    pub total_color_runs: usize,
    pub unique_color_classes: usize,
}

impl ColoredDBG {
    /// Builds the colored compacted De Bruijn graph across all 64 bacterial assemblies.
    pub fn build(dataset: &PanGenomeDataset) -> Self {
        let mut table: HashMap<u64, KmerNode, Xxh3BuildHasher> =
            HashMap::with_capacity_and_hasher(65536, Xxh3BuildHasher);

        // Pass 1: Extract all canonical k-mers, accumulate 64-bit strain colors,
        // and record bidirected De Bruijn adjacency bits.
        for strain in &dataset.strains {
            let bit = 1u64 << strain.strain_id;
            for contig in &strain.contigs_2bit {
                if contig.len() < K {
                    continue;
                }
                let mut cur = pack_kmer_slice(&contig[..K]);
                let (mut prev_c, mut prev_fwd) = canonical_kmer(cur);
                {
                    let e = table.entry(prev_c).or_default();
                    e.color |= bit;
                }
                for &b_right in &contig[K..] {
                    let b_left = left_base_k(cur);
                    let next = push_right_k(cur, b_right);
                    let (next_c, next_fwd) = canonical_kmer(next);

                    // Outgoing edge on prev
                    {
                        let ep = table.get_mut(&prev_c).unwrap();
                        if prev_fwd {
                            ep.out_fwd |= 1u8 << (b_right & 3);
                        } else {
                            ep.out_rev |= 1u8 << (b_right & 3);
                        }
                    }
                    // Incoming edge on next (represented as outgoing edge of revcomp(next))
                    {
                        let en = table.entry(next_c).or_default();
                        en.color |= bit;
                        let comp_left = comp_base(b_left);
                        if next_fwd {
                            en.out_rev |= 1u8 << comp_left;
                        } else {
                            en.out_fwd |= 1u8 << comp_left;
                        }
                    }

                    cur = next;
                    prev_c = next_c;
                    prev_fwd = next_fwd;
                }
            }
        }

        let total_kmers = table.len();

        // Sort canonical k-mers for 100% deterministic compaction order.
        let mut sorted_kmers: Vec<u64> = table.keys().copied().collect();
        sorted_kmers.sort_unstable();

        let mut unitigs: Vec<Unitig> = Vec::with_capacity(sorted_kmers.len() / 8 + 64);

        // Pass 2: Compact maximal non-branching paths into unitigs.
        for &seed in &sorted_kmers {
            if table.get(&seed).unwrap().visited {
                continue;
            }
            table.get_mut(&seed).unwrap().visited = true;

            // Extend right from `seed` (forward orientation)
            let mut right_bases: Vec<u8> = Vec::new();
            let mut right_colors: Vec<u64> = Vec::new();
            let mut is_circular = false;

            let mut cur = seed;
            loop {
                let (cc, is_fwd) = canonical_kmer(cur);
                let out_mask = {
                    let node = table.get(&cc).unwrap();
                    if is_fwd { node.out_fwd } else { node.out_rev }
                };
                if out_mask.count_ones() != 1 {
                    break;
                }
                let b = out_mask.trailing_zeros() as u8;
                let next = push_right_k(cur, b);
                let (cn, is_fwd_n) = canonical_kmer(next);
                let (in_mask_n, already_visited, col_n) = match table.get(&cn) {
                    Some(n) => (
                        if is_fwd_n { n.out_rev } else { n.out_fwd },
                        n.visited,
                        n.color,
                    ),
                    None => break,
                };
                if in_mask_n.count_ones() != 1 {
                    break;
                }
                if already_visited {
                    if cn == seed {
                        is_circular = true;
                    }
                    break;
                }
                table.get_mut(&cn).unwrap().visited = true;
                right_bases.push(b);
                right_colors.push(col_n);
                cur = next;
            }

            // Extend left from `seed` (by extending right from revcomp(seed))
            let mut left_bases_rev: Vec<u8> = Vec::new();
            let mut left_colors_rev: Vec<u64> = Vec::new();
            if !is_circular {
                let mut cur_rc = revcomp_packed(seed, K);
                loop {
                    let (cc, is_fwd) = canonical_kmer(cur_rc);
                    let out_mask = {
                        let node = table.get(&cc).unwrap();
                        if is_fwd { node.out_fwd } else { node.out_rev }
                    };
                    if out_mask.count_ones() != 1 {
                        break;
                    }
                    let b = out_mask.trailing_zeros() as u8;
                    let next_rc = push_right_k(cur_rc, b);
                    let (cn, is_fwd_n) = canonical_kmer(next_rc);
                    let (in_mask_n, already_visited, col_n) = match table.get(&cn) {
                        Some(n) => (
                            if is_fwd_n { n.out_rev } else { n.out_fwd },
                            n.visited,
                            n.color,
                        ),
                        None => break,
                    };
                    if in_mask_n.count_ones() != 1 || already_visited {
                        break;
                    }
                    table.get_mut(&cn).unwrap().visited = true;
                    // Appending `b` to revcomp corresponds to prepending `comp_base(b)` to forward
                    left_bases_rev.push(comp_base(b));
                    left_colors_rev.push(col_n);
                    cur_rc = next_rc;
                }
            }

            // Assemble full unitig sequence and per-k-mer color vector
            let seed_color = table.get(&seed).unwrap().color;
            let num_kmers_u = left_colors_rev.len() + 1 + right_colors.len();
            let mut seq = Vec::with_capacity(num_kmers_u + K - 1);
            let mut colors = Vec::with_capacity(num_kmers_u);

            for &b in left_bases_rev.iter().rev() {
                seq.push(b);
            }
            unpack_kmer(seed, &mut seq);
            seq.extend_from_slice(&right_bases);

            for &c in left_colors_rev.iter().rev() {
                colors.push(c);
            }
            colors.push(seed_color);
            colors.extend_from_slice(&right_colors);

            // Canonicalize unitig orientation so the lexicographically smaller strand is stored
            let rc_seq = revcomp_seq(&seq);
            if rc_seq < seq {
                seq = rc_seq;
                colors.reverse();
            }

            // Compute RLE color segments, union color, and intersection color
            let mut rle_colors: Vec<ColorRun> = Vec::with_capacity(4);
            let mut union_color = 0u64;
            let mut inter_color = u64::MAX;
            for &c in &colors {
                union_color |= c;
                inter_color &= c;
                if let Some(last) = rle_colors.last_mut() {
                    if last.color == c {
                        last.count += 1;
                        continue;
                    }
                }
                rle_colors.push(ColorRun { count: 1, color: c });
            }

            let uid = unitigs.len() as u32;
            unitigs.push(Unitig {
                id: uid,
                seq,
                colors,
                rle_colors,
                union_color,
                inter_color,
                is_circular,
            });
        }

        // Pass 3: Build Bifrost Minimizer Index + RoaringBitmap per-strain unitig index + Color classes
        let mut minimizer_index: HashMap<u64, Vec<MinimizerEntry>, Xxh3BuildHasher> =
            HashMap::with_capacity_and_hasher(unitigs.len() * 4 + 256, Xxh3BuildHasher);
        let mut strain_unitigs: Vec<RoaringBitmap> =
            (0..NUM_STRAINS).map(|_| RoaringBitmap::new()).collect();
        let mut color_class_set: HashMap<u64, u32, Xxh3BuildHasher> =
            HashMap::with_capacity_and_hasher(2048, Xxh3BuildHasher);
        let mut total_color_runs = 0usize;

        for u in &unitigs {
            total_color_runs += u.rle_colors.len();
            for run in &u.rle_colors {
                let next_id = color_class_set.len() as u32;
                color_class_set.entry(run.color).or_insert(next_id);
            }

            // Update inverted RoaringBitmap index for every strain present on this unitig
            let mut mask = u.union_color;
            while mask != 0 {
                let s = mask.trailing_zeros() as usize;
                strain_unitigs[s].insert(u.id);
                mask &= mask - 1;
            }

            // Index canonical minimizers along the unitig (deduplicated per contiguous minimizer run
            // with per-kmer entry so lookup resolves directly to unitig offset)
            let mut kmer = pack_kmer_slice(&u.seq[..K]);
            let num_kmers = u.colors.len();
            for off in 0..num_kmers {
                let (ck, _) = canonical_kmer(kmer);
                let min_m = kmer_minimizer(ck);
                minimizer_index
                    .entry(min_m)
                    .or_default()
                    .push(MinimizerEntry {
                        unitig_id: u.id,
                        kmer_offset: off as u32,
                    });
                if off + K < u.seq.len() {
                    kmer = push_right_k(kmer, u.seq[off + K]);
                }
            }
        }

        Self {
            unitigs,
            minimizer_index,
            strain_unitigs,
            total_kmers,
            total_color_runs,
            unique_color_classes: color_class_set.len(),
        }
    }

    /// Queries a single canonical k-mer via the Bifrost minimizer index -> unitig verification.
    /// Returns its 64-bit strain-color bitset if present in the colored DBG.
    #[inline]
    pub fn lookup_kmer_color(&self, canon_kmer: u64) -> Option<u64> {
        let min_m = kmer_minimizer(canon_kmer);
        let bucket = self.minimizer_index.get(&min_m)?;
        for entry in bucket {
            let u = &self.unitigs[entry.unitig_id as usize];
            let off = entry.kmer_offset as usize;
            let raw = pack_kmer_slice(&u.seq[off..off + K]);
            let (ck, _) = canonical_kmer(raw);
            if ck == canon_kmer {
                return Some(u.colors[off]);
            }
        }
        None
    }
}
