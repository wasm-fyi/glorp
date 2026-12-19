#![no_std]

extern crate alloc;

mod alloc_bump;
mod fm_index;
mod genome;
mod suffix;

use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use fm_index::FmIndex;
use genome::generate_bacterial_chromosome;
use smallvec::SmallVec;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn verify_kat() -> u64 {
    let ref_seq = b"GATTACAGATTACA$";
    let idx = FmIndex::build(ref_seq);

    // Exact interval checks
    if idx.count(b"GATTACA") != 2 {
        return 0xDEAD_0010;
    }
    if idx.count(b"ACA") != 2 {
        return 0xDEAD_0011;
    }
    if idx.count(b"CAGATT") != 1 {
        return 0xDEAD_0012;
    }
    if idx.count(b"GGGG") != 0 {
        return 0xDEAD_0013;
    }

    let mut hits: SmallVec<[u32; 16]> = SmallVec::new();
    let cnt = idx.locate_into(b"GATTACA", &mut hits, 16);
    if cnt != 2 || hits.len() != 2 {
        return 0xDEAD_0014;
    }
    hits.sort_unstable();
    if hits.as_slice() != &[0u32, 7u32] {
        return 0xDEAD_0015;
    }
    for &pos in &hits {
        let p = pos as usize;
        if &ref_seq[p..p + 7] != b"GATTACA" {
            return 0xDEAD_0016;
        }
    }
    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let kat = verify_kat();
    if kat != 0 {
        return kat;
    }

    let chrom = generate_bacterial_chromosome(0x9E37_79B9_7F4A_7C15, 16384);
    let fm = FmIndex::build(&chrom);

    let mut hasher = Xxh64::new(0x517C_C1B7_2722_0A95);
    hasher.update(&(fm.dollar_pos as u64).to_le_bytes());
    for &c in &fm.c_table {
        hasher.update(&c.to_le_bytes());
    }

    let mut hits: SmallVec<[u32; 16]> = SmallVec::new();
    let mut rng = 0xBF58_476D_1CE4_E5B9u64;
    let bases = [b'A', b'C', b'G', b'T'];
    let n = chrom.len() - 1;
    let mut query_buf = [0u8; 31];

    // Run 480 diverse k-mer backward-search queries (lengths 8..31, exact + mutated + repeat regions)
    for q_idx in 0..480usize {
        rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let klen = 8 + ((rng >> 32) as usize % 24); // 8..31 bp
        let start = if q_idx % 5 == 0 {
            // Query inside conserved rRNA operon (4x repeats)
            640 + (q_idx % 120)
        } else if q_idx % 5 == 1 {
            // Query inside IS element (multi-copy)
            1400 + (q_idx % 16)
        } else {
            ((rng >> 16) as usize) % (n - klen)
        };
        query_buf[..klen].copy_from_slice(&chrom[start..start + klen]);

        // Every 4th query gets a point mutation in the middle to exercise miss paths
        let expect_present = if q_idx % 4 == 3 {
            let mid = klen / 2;
            let orig = query_buf[mid];
            query_buf[mid] = bases[((orig as usize) + 1) & 3];
            if query_buf[mid] == orig {
                query_buf[mid] = b'C';
            }
            false
        } else {
            true
        };

        let query = &query_buf[..klen];
        let range = fm.backward_search(query);
        match range {
            Some((sp, ep)) => {
                hasher.update(&(sp as u32).to_le_bytes());
                hasher.update(&(ep as u32).to_le_bytes());
                let total = fm.locate_into(query, &mut hits, 16);
                hasher.update(&(total as u32).to_le_bytes());
                for &pos in &hits {
                    let p = pos as usize;
                    if p + klen > n || &chrom[p..p + klen] != query {
                        return 0xDEAD_0030;
                    }
                    hasher.update(&pos.to_le_bytes());
                }
            }
            None => {
                if expect_present {
                    return 0xDEAD_0040;
                }
                hasher.update(&0xFFFF_FFFFu32.to_le_bytes());
            }
        }
    }

    hasher.digest()
}
