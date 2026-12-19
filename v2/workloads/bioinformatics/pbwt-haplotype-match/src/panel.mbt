pub struct SnpPanel {
  num_haps : Int
  num_sites : Int
  // Row-major by site: alleles[site * num_haps + hap] in {0, 1}
  alleles : Array[Int]
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

/// Synthesizes a biobank-like phased haplotype panel with founder haplotypes,
/// recombination breakpoints, rare variants, and planted IBD segments.
pub fn build_biobank_panel(seed : UInt64, num_haps : Int, num_sites : Int) -> SnpPanel {
  let num_founders = 16
  let founders : Array[Int] = Array::make(num_sites * num_founders, 0)
  let mut rng = seed

  // 1. Generate founder haplotypes with site-specific minor allele frequencies
  for k = 0; k < num_sites; k = k + 1 {
    rng = xorshift64(rng)
    let maf_pct = 5 + (rng % 41UL).to_int() // MAF 5%..45%
    for f = 0; f < num_founders; f = f + 1 {
      rng = xorshift64(rng)
      let allele = if (rng % 100UL).to_int() < maf_pct { 1 } else { 0 }
      founders[k * num_founders + f] = allele
    }
  }

  // 2. Build cohort haplotypes as mosaics of founders + de novo mutations + planted IBD tracts
  let alleles : Array[Int] = Array::make(num_sites * num_haps, 0)
  for h = 0; h < num_haps; h = h + 1 {
    rng = xorshift64(rng + h.to_uint64() * 0x9E3779B97F4A7C15UL)
    let mut cur_founder = (rng % num_founders.to_uint64()).to_int()
    for k = 0; k < num_sites; k = k + 1 {
      rng = xorshift64(rng)
      // Recombination event roughly every ~32 sites
      if (rng & 31UL) == 0UL {
        cur_founder = ((rng >> 5) % num_founders.to_uint64()).to_int()
      }
      let mut a = founders[k * num_founders + cur_founder]
      // Occasional mutation / gene conversion (~1.5%)
      if ((rng >> 10) % 64UL) == 0UL {
        a = 1 - a
      }
      alleles[k * num_haps + h] = a
    }
  }

  // 3. Plant explicit long shared IBD tracts between distant haplotypes
  let num_tracts = 24
  for t = 0; t < num_tracts; t = t + 1 {
    let h_src = (t * 7) % num_haps
    let h_dst = (h_src + 19 + t * 3) % num_haps
    let start_k = (t * 17) % (num_sites - 72)
    let tract_len = 36 + (t % 4) * 12 // 36..72 SNPs
    for k = start_k; k < start_k + tract_len; k = k + 1 {
      alleles[k * num_haps + h_dst] = alleles[k * num_haps + h_src]
    }
  }

  { num_haps, num_sites, alleles }
}
