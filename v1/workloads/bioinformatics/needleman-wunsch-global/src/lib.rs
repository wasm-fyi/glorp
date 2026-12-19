#![no_std]

mod nw;

use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use nw::{needleman_wunsch_align, NwWorkspace, ScoringScheme, MAX_SEQ_LEN};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct BenchState {
    nw: NwWorkspace,
    ref_seq: [u8; MAX_SEQ_LEN],
    qry_seq: [u8; MAX_SEQ_LEN],
}

static STATE: StateCell<BenchState> = StateCell(UnsafeCell::new(BenchState {
    nw: NwWorkspace::new(),
    ref_seq: [b'A'; MAX_SEQ_LEN],
    qry_seq: [b'A'; MAX_SEQ_LEN],
}));

fn verify_textbook_nw(ws: &mut NwWorkspace) -> bool {
    // Classic alignment: GATTACA vs GCATGCT under (+1, -1, -1) -> optimal score = 0
    let s1 = b"GATTACA";
    let s2 = b"GCATGCT";
    let res = needleman_wunsch_align(
        ws,
        s1,
        s2,
        ScoringScheme {
            match_score: 1,
            mismatch_score: -1,
            gap_score: -1,
        },
    );
    if !res.valid || res.score != 0 {
        return false;
    }

    // Identical sequences must yield single `=` run with score == len * match_score
    let s3 = b"ACGTACGTACGT";
    let res2 = needleman_wunsch_align(
        ws,
        s3,
        s3,
        ScoringScheme {
            match_score: 2,
            mismatch_score: -3,
            gap_score: -4,
        },
    );
    if !res2.valid || res2.score != 24 || res2.op_count != 1 {
        return false;
    }
    &ws.cigar_ascii[..res2.cigar_len] == b"12="
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let st = unsafe { &mut *STATE.0.get() };

    if !verify_textbook_nw(&mut st.nw) {
        return 0xDEAD_0001;
    }

    let schemes = [
        ScoringScheme {
            match_score: 2,
            mismatch_score: -3,
            gap_score: -4,
        },
        ScoringScheme {
            match_score: 5,
            mismatch_score: -4,
            gap_score: -6,
        },
        ScoringScheme {
            match_score: 1,
            mismatch_score: -1,
            gap_score: -2,
        },
    ];

    let bases = [b'A', b'C', b'G', b'T'];
    let mut rng = ChaCha8Rng::seed_from_u64(0xB10F_0202_6000_0042);
    let mut hasher = Xxh64::new(0x1337_BEEF_CAFE_BABE);

    for pair_idx in 0..36usize {
        let rlen = 96 + (rng.next_u32() as usize % 29); // 96..124 bp
        for i in 0..rlen {
            st.ref_seq[i] = bases[(rng.next_u32() as usize) & 3];
        }

        // Synthesize homologous query sequence with SNPs & micro-indels
        let mut ri = 0usize;
        let mut qi = 0usize;
        while ri < rlen && qi < MAX_SEQ_LEN - 4 {
            let p = rng.next_u32() % 100;
            if p < 7 {
                // SNP
                let cur = st.ref_seq[ri];
                let mut alt = bases[(rng.next_u32() as usize) & 3];
                if alt == cur {
                    alt = if cur == b'A' { b'G' } else { b'A' };
                }
                st.qry_seq[qi] = alt;
                qi += 1;
                ri += 1;
            } else if p < 10 {
                // 1-2bp insertion
                let ilen = 1 + (rng.next_u32() as usize & 1);
                for _ in 0..ilen {
                    if qi < MAX_SEQ_LEN {
                        st.qry_seq[qi] = bases[(rng.next_u32() as usize) & 3];
                        qi += 1;
                    }
                }
            } else if p < 13 {
                // 1-2bp deletion
                let dlen = 1 + (rng.next_u32() as usize & 1);
                ri += dlen;
            } else {
                st.qry_seq[qi] = st.ref_seq[ri];
                qi += 1;
                ri += 1;
            }
        }

        let scheme = schemes[pair_idx % schemes.len()];
        let summary = needleman_wunsch_align(
            &mut st.nw,
            &st.qry_seq[..qi],
            &st.ref_seq[..rlen],
            scheme,
        );
        if !summary.valid {
            return 0xDEAD_0002;
        }

        hasher.update(&summary.score.to_le_bytes());
        hasher.update(&summary.matches.to_le_bytes());
        hasher.update(&summary.mismatches.to_le_bytes());
        hasher.update(&summary.insertions.to_le_bytes());
        hasher.update(&summary.deletions.to_le_bytes());
        hasher.update(&(summary.op_count as u32).to_le_bytes());
        hasher.update(&st.nw.cigar_ascii[..summary.cigar_len]);
    }

    hasher.digest()
}
