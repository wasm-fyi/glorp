mod bwt;
mod chaining;
mod fmd_index;
mod simd_utils;
mod smem;

use bwt::build_fmd_bwt;
use chaining::chain_and_filter_seeds;
use simd_utils::reverse_complement_simd;
use smem::collect_read_smems;
use xxhash_rust::xxh3::xxh3_64;

const REF_LEN: usize = 12288;
const NUM_READS: usize = 36;
const READ_LEN: usize = 240;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn fnv64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn synth_reference(len: usize) -> Vec<u8> {
    let mut rng = 0xB4A3E35EED000001u64;
    let mut ref_seq = Vec::with_capacity(len);
    for _ in 0..len {
        ref_seq.push((splitmix64(&mut rng) & 3) as u8);
    }
    // Inject segmental duplications and 120bp Alu-like repeat families
    let repeat_unit: Vec<u8> = ref_seq[1024..1144].to_vec();
    for &offset in &[2400usize, 5120, 7680, 10240] {
        if offset + repeat_unit.len() <= len {
            ref_seq[offset..offset + repeat_unit.len()].copy_from_slice(&repeat_unit);
        }
    }
    ref_seq
}

fn synth_reads(ref_seq: &[u8]) -> Vec<Vec<u8>> {
    let mut rng = 0x111A4A3E30000099u64;
    let mut reads = Vec::with_capacity(NUM_READS);
    let mut rc_tmp = vec![0u8; READ_LEN];

    for idx in 0..NUM_READS {
        let start = (idx * 311 + 128) % (ref_seq.len() - READ_LEN - 16);
        let mut r = ref_seq[start..start + READ_LEN].to_vec();

        // Plant SNPs and a small 2bp deletion in every 4th read to trigger re-seeding & chaining
        if idx % 3 == 1 {
            r[72] = (r[72] + 1) & 3;
            r[155] = (r[155] + 2) & 3;
        }
        if idx % 4 == 2 {
            r.copy_within(122..READ_LEN, 120);
            r[READ_LEN - 2] = (splitmix64(&mut rng) & 3) as u8;
            r[READ_LEN - 1] = (splitmix64(&mut rng) & 3) as u8;
        }

        // Reverse-complement odd reads to exercise bidirectional FMD-index strand mapping
        if (idx & 1) == 1 {
            reverse_complement_simd(&r, &mut rc_tmp);
            r.copy_from_slice(&rc_tmp);
        }
        reads.push(r);
    }
    reads
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ref_seq = synth_reference(REF_LEN);
    let fmd = build_fmd_bwt(&ref_seq);
    let reads = synth_reads(&ref_seq);

    let mut crc = crc32fast::Hasher::new();
    crc.update(&fmd.bwt);
    let bwt_crc = crc.finalize();

    let mut h = 14695981039346656037u64;
    h = fnv64(h, fmd.ref_len as u64);
    h = fnv64(h, xxh3_64(&fmd.bwt));
    h = fnv64(h, bwt_crc as u64);

    for read in &reads {
        let smems = collect_read_smems(&fmd, read, 17, 3, 12);
        h = fnv64(h, smems.len() as u64);
        for s in &smems {
            h = fnv64(h, ((s.q_start as u64) << 16) | (s.q_end as u64));
            h = fnv64(h, s.interval.size as u64);
        }

        let chains = chain_and_filter_seeds(&fmd, &smems, REF_LEN);
        h = fnv64(h, chains.len() as u64);
        for c in &chains {
            h = fnv64(h, ((c.q_beg as u64) << 16) | (c.q_end as u64));
            h = fnv64(h, c.r_beg as u64);
            h = fnv64(h, c.r_end as u64);
            h = fnv64(h, c.weight as u64);
            h = fnv64(h, c.num_seeds as u64);
            h = fnv64(h, c.mapq_est as u64);
            h = fnv64(h, c.is_rev as u64);
        }
    }

    h
}
