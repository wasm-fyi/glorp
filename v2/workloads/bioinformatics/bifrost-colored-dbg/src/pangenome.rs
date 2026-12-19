use crate::kmer::encode_ascii_dna_simd128;

pub const NUM_STRAINS: usize = 64;
pub const NUM_ARGS: usize = 12;

/// Deterministic SplitMix64 PRNG for reproducible pan-genome synthesis.
#[derive(Clone)]
pub struct Rng64 {
    state: u64,
}

impl Rng64 {
    pub fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    #[inline]
    pub fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    #[inline]
    pub fn next_usize(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

const ASCII_BASES: [u8; 4] = [b'A', b'C', b'G', b'T'];

fn gen_ascii_dna(rng: &mut Rng64, len: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(len);
    for _ in 0..len {
        out.push(ASCII_BASES[(rng.next_u64() & 3) as usize]);
    }
    out
}

fn mutate_ascii_dna(rng: &mut Rng64, src: &[u8], snp_permille: usize, indel_permille: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(src.len() + 16);
    let mut i = 0usize;
    while i < src.len() {
        let r = rng.next_usize(1000);
        if r < snp_permille {
            let old = src[i];
            let mut nb = ASCII_BASES[(rng.next_u64() & 3) as usize];
            if nb == old {
                nb = ASCII_BASES[((rng.next_u64() + 1) & 3) as usize];
                if nb == old {
                    nb = if old == b'A' { b'G' } else { b'A' };
                }
            }
            out.push(nb);
            i += 1;
        } else if r < snp_permille + indel_permille {
            if (rng.next_u64() & 1) == 0 && i + 2 < src.len() {
                // 1-2 bp deletion
                i += 1 + (rng.next_u64() & 1) as usize;
            } else {
                // 1-2 bp insertion
                out.push(src[i]);
                out.push(ASCII_BASES[(rng.next_u64() & 3) as usize]);
                i += 1;
            }
        } else {
            out.push(src[i]);
            i += 1;
        }
    }
    out
}

/// An antibiotic resistance gene cassette with known ground-truth carrier mask.
pub struct ArgCassette {
    pub name: &'static str,
    pub seq_2bit: Vec<u8>,
    pub expected_carriers: u64,
}

/// A bacterial assembly consisting of one or more contigs (chromosome + mobile plasmids/islands).
pub struct StrainAssembly {
    pub strain_id: usize,
    pub contigs_2bit: Vec<Vec<u8>>,
}

/// Complete 64-strain bacterial pan-genome benchmark dataset.
pub struct PanGenomeDataset {
    pub strains: Vec<StrainAssembly>,
    pub arg_panel: Vec<ArgCassette>,
    pub divergent_queries: Vec<(&'static str, Vec<u8>, u64)>,
    pub negative_controls: Vec<(&'static str, Vec<u8>)>,
    pub mlst_alleles: Vec<Vec<u8>>,
}

/// Generates a realistic 64-strain bacterial pan-genome with:
/// - 4 clonal lineages (16 strains each, subdivided into 16 sub-clades of 4)
/// - Core chromosome (~2,800 bp) evolving along the phylogenetic tree with SNPs, indels, and recombination
/// - 6 accessory genomic islands (~340 bp each) shared across clades
/// - 12 antibiotic resistance gene (ARG) cassettes (240–360 bp) horizontally transferred across strain subsets
/// - 8 MLST housekeeping allele queries + 4 mutated ARG queries + 2 absent negative controls
pub fn generate_pangenome() -> PanGenomeDataset {
    let mut rng = Rng64::new(0xB1F5_2026_0064_DA7A);

    // 1. Ancestral core chromosome (~2,800 bp)
    let root_chr = gen_ascii_dna(&mut rng, 2800);

    // 2. 4 Lineage founders diverging by ~1.2% SNPs + small indels
    let mut lineage_chrs = Vec::with_capacity(4);
    for _ in 0..4 {
        lineage_chrs.push(mutate_ascii_dna(&mut rng, &root_chr, 12, 2));
    }

    // 3. 16 sub-clade founders (4 per lineage) diverging by another ~0.6%
    let mut subclade_chrs = Vec::with_capacity(16);
    for l in 0..4 {
        for _ in 0..4 {
            subclade_chrs.push(mutate_ascii_dna(&mut rng, &lineage_chrs[l], 6, 1));
        }
    }

    // 4. 6 accessory mobile genomic islands (~340 bp each) with clade/mosaic distributions
    let island_masks: [u64; 6] = [
        0x0000_0000_FFFF_FFFF, // Lineages 0+1
        0xFFFF_FFFF_0000_0000, // Lineages 2+3
        0x00FF_00FF_00FF_00FF, // Alternating 8-strain clusters
        0xF0F0_F0F0_F0F0_F0F0, // Subclades 1,3,5,...
        0x0000_FFFF_FFFF_0000, // Lineages 1+2
        0x5555_5555_5555_5555, // Even-numbered strains (horizontal plasmid)
    ];
    let mut islands_ascii = Vec::with_capacity(6);
    for _ in 0..6 {
        islands_ascii.push(gen_ascii_dna(&mut rng, 340));
    }

    // 5. 12 Antibiotic Resistance Gene (ARG) cassettes with realistic epidemiological carrier masks
    const ARG_SPECS: [(&str, usize, u64); NUM_ARGS] = [
        ("blaTEM-1", 320, 0x0000_FFFF_00FF_000F),
        ("mecA", 360, 0x0F0F_0000_F0F0_0000),
        ("vanA", 310, 0x0000_0000_0000_FFFF),
        ("tetM", 340, 0xFFFF_0000_0000_FFFF),
        ("ermB", 290, 0x3333_3333_3333_3333),
        ("aac6-Ib", 280, 0x00FF_FF00_00FF_FF00),
        ("sul1", 300, 0xFFFF_FFFF_FFFF_0000),
        ("dfrA1", 260, 0x0000_00FF_FF00_0000),
        ("qnrS1", 270, 0x8001_8001_8001_8001),
        ("mcr-1", 330, 0x0000_0000_000F_0000),
        ("blaCTX-M-15", 350, 0xF000_F000_F000_F000),
        ("blaNDM-1", 340, 0x0000_0000_0000_00C3),
    ];

    let mut arg_ascii_seqs = Vec::with_capacity(NUM_ARGS);
    let mut arg_panel = Vec::with_capacity(NUM_ARGS);
    for &(name, len, carriers) in &ARG_SPECS {
        let ascii = gen_ascii_dna(&mut rng, len);
        let seq_2bit = encode_ascii_dna_simd128(&ascii);
        arg_ascii_seqs.push(ascii);
        arg_panel.push(ArgCassette {
            name,
            seq_2bit,
            expected_carriers: carriers,
        });
    }

    // 6. Assemble all 64 bacterial strains
    let mut strains = Vec::with_capacity(NUM_STRAINS);
    for s in 0..NUM_STRAINS {
        let lineage = s / 16;
        let subclade = s / 4;
        let bit = 1u64 << s;

        // Strain chromosome: sub-clade genome + strain-level micro-evolution (0.3% SNP)
        let mut chr = mutate_ascii_dna(&mut rng, &subclade_chrs[subclade], 3, 0);

        // Homologous recombination event in every 5th strain (import 220bp patch from another lineage)
        if s % 5 == 2 {
            let donor = &lineage_chrs[(lineage + 1) % 4];
            let start = 400 + (s * 29) % 1800;
            let patch_len = 220.min(chr.len().saturating_sub(start)).min(donor.len().saturating_sub(start));
            chr[start..start + patch_len].copy_from_slice(&donor[start..start + patch_len]);
        }

        // Insert carried genomic islands into chromosome or secondary contig
        let mut contigs_ascii: Vec<Vec<u8>> = Vec::with_capacity(4);
        let mut plasmid = Vec::new();
        for (idx, &mask) in island_masks.iter().enumerate() {
            if (mask & bit) != 0 {
                // Slight island divergence (0.2% SNP)
                let isl = mutate_ascii_dna(&mut rng, &islands_ascii[idx], 2, 0);
                if idx % 2 == 0 {
                    chr.extend_from_slice(&isl);
                } else {
                    plasmid.extend_from_slice(&isl);
                }
            }
        }

        // Insert carried ARG cassettes (integron/plasmid cassette array)
        let mut resistance_cassette = Vec::new();
        for (a_idx, &(_, _, mask)) in ARG_SPECS.iter().enumerate() {
            if (mask & bit) != 0 {
                // Most carriers have exact ARG sequence; 1 in 8 has a single silent SNP
                let mut gene = arg_ascii_seqs[a_idx].clone();
                if (s + a_idx) % 8 == 3 {
                    let pos = (s * 17 + a_idx * 31) % gene.len();
                    gene[pos] = if gene[pos] == b'A' { b'G' } else { b'A' };
                }
                resistance_cassette.extend_from_slice(&gene);
            }
        }

        contigs_ascii.push(chr);
        if !plasmid.is_empty() {
            contigs_ascii.push(plasmid);
        }
        if !resistance_cassette.is_empty() {
            contigs_ascii.push(resistance_cassette);
        }

        // Encode all contigs using Wasm SIMD128 ASCII->2-bit encoder
        let contigs_2bit = contigs_ascii
            .iter()
            .map(|c| encode_ascii_dna_simd128(c))
            .collect();

        strains.push(StrainAssembly {
            strain_id: s,
            contigs_2bit,
        });
    }

    // 7. Build divergent ARG queries (~1.5% mutated clinical alleles) and negative controls
    let mut divergent_queries = Vec::with_capacity(4);
    for &idx in &[0usize, 1, 4, 10] {
        let mut_ascii = mutate_ascii_dna(&mut rng, &arg_ascii_seqs[idx], 15, 0);
        divergent_queries.push((
            ARG_SPECS[idx].0,
            encode_ascii_dna_simd128(&mut_ascii),
            ARG_SPECS[idx].2,
        ));
    }

    let neg1 = gen_ascii_dna(&mut rng, 300);
    let neg2 = gen_ascii_dna(&mut rng, 340);
    let negative_controls = vec![
        ("absent_control_1", encode_ascii_dna_simd128(&neg1)),
        ("absent_control_2", encode_ascii_dna_simd128(&neg2)),
    ];

    // 8. Build 8 MLST locus alleles sampled from the 4 lineage founders
    let mut mlst_alleles = Vec::with_capacity(8);
    for l in 0..4 {
        let slice1 = &lineage_chrs[l][200..380];
        let slice2 = &lineage_chrs[l][1200..1380];
        mlst_alleles.push(encode_ascii_dna_simd128(slice1));
        mlst_alleles.push(encode_ascii_dna_simd128(slice2));
    }

    PanGenomeDataset {
        strains,
        arg_panel,
        divergent_queries,
        negative_controls,
        mlst_alleles,
    }
}
