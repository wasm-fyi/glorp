#![no_std]

extern crate alloc;

mod alloc_bump;
mod bidi_data;
mod uax9;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use uax9::run_bidi_paragraph;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn str_to_cps(s: &str) -> Vec<u32> {
    let mut v = Vec::new();
    for ch in s.chars() {
        v.push(ch as u32);
    }
    v
}

fn verify_uax9_kat() -> u64 {
    // 1. Classic UAX #9 mixed LTR + RTL + digits: "car שלום 123"
    //    Logical:  [c, a, r, ' ', ש, ל, ו, ם, ' ', 1, 2, 3]
    //    Levels:    0  0  0   0   1  1  1  1   1   2  2  2
    //    Visual:   "car 123 םולש" -> [0, 1, 2, 3, 9, 10, 11, 8, 7, 6, 5, 4]
    let p1 = str_to_cps("car שלום 123");
    let r1 = run_bidi_paragraph(&p1, None);
    if r1.para_level != 0 {
        return 0xDEAD_0010;
    }
    let expected_v1 = [0usize, 1, 2, 3, 9, 10, 11, 8, 7, 6, 5, 4];
    if r1.visual_indices.as_slice() != &expected_v1 {
        return 0xDEAD_0011;
    }

    // 2. RTL paragraph starting with Arabic AL + European digits -> W2 turns EN into AN (level 2),
    //    so digits stay left-to-right visually inside an RTL line!
    let p2 = str_to_cps("مرحبا 2026 بكم");
    let r2 = run_bidi_paragraph(&p2, None);
    if r2.para_level != 1 {
        return 0xDEAD_0012;
    }
    // Check that '2','0','2','6' have level 2 and stay in order '2','0','2','6' in visual output
    if r2.levels[6] != 2 || r2.levels[9] != 2 {
        return 0xDEAD_0013;
    }
    let mut pos_2 = None;
    let mut pos_6 = None;
    for (vi, &cp) in r2.visual_codepoints.iter().enumerate() {
        if cp == '2' as u32 && pos_2.is_none() {
            pos_2 = Some(vi);
        }
        if cp == '6' as u32 {
            pos_6 = Some(vi);
        }
    }
    if !(pos_2.is_some() && pos_6.is_some() && pos_2.unwrap() < pos_6.unwrap()) {
        return 0xDEAD_0014;
    }

    // 3. N0 Paired Bracket + L4 Mirroring in RTL context:
    //    "שלום (עולם)" -> '(' and ')' resolve to R (level 1) and mirror visually!
    let p3 = str_to_cps("שלום (עולם)");
    let r3 = run_bidi_paragraph(&p3, None);
    if r3.mirrored_count != 2 || r3.levels[5] != 1 || r3.levels[10] != 1 {
        return 0xDEAD_0015;
    }

    // 4. Directional isolate LRI/RLI/PDI isolating inner RTL from outer numbers:
    //    RLI "123" PDI in LTR context -> isolate sequence runs independently
    let p4 = str_to_cps("Item \u{2067}אבג (12)\u{2069} end");
    let r4 = run_bidi_paragraph(&p4, None);
    if r4.para_level != 0 || r4.isolating_runs_count < 2 {
        return 0xDEAD_0016;
    }

    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let kat_err = verify_uax9_kat();
    if kat_err != 0 {
        return kat_err;
    }

    let corpus: [&str; 12] = [
        "The quick brown fox שלום עולם jumps over 42 lazy dogs.",
        "مرحبا بكم في 2026 OpenAI & Wasm (نسخة 1.0)!",
        "Order #4096: \u{2067}سعر المنتج $129.99 + 15%\u{2069} shipped on 12/18.",
        "Math expression: \u{2066}(a + b) * [c - d]\u{2069} <= \u{2067}س + ص * (ع - ك)\u{2069}",
        "Nested isolates: \u{2068}שלום \u{2066}Rust (UAX #9) [v1.0]\u{2069} בידי\u{2069}!",
        "Legacy embeddings: \u{202B}קוד \u{202A}100-200\u{202C} בדיקה\u{202C}   ",
        "Override test: \u{202E}ABC 123\u{202C} and \u{202D}אבג 456\u{202C}.",
        "Brackets in RTL: אלף [בית (גימל {דלת})] תו.",
        "Arabic-Indic digits ١٢٣٤ + European 5678 + currency €99,50.",
        "Combining marks: שָׁלוֹם عَرَبِيَّة + café résumé naïve.",
        "FSI auto-detect: \u{2068}Hello\u{2069} vs \u{2068}مرحبا\u{2069} inside \u{2067}قائمة\u{2069}.",
        "Complex punctuation: «שלום» — ‹عالم› — ⟨vector 2D⟩ — \"quoted\" (nested [1/2])!",
    ];

    let mut hasher = Xxh64::new(0x0A99_B1D1_C0DE_0006);

    for pass in 0..6u32 {
        let forced = match pass % 3 {
            0 => None,
            1 => Some(0),
            _ => Some(1),
        };
        for &line in &corpus {
            let cps = str_to_cps(line);
            let res = run_bidi_paragraph(&cps, forced);

            hasher.update(&[res.para_level]);
            hasher.update(&res.mirrored_count.to_le_bytes());
            hasher.update(&res.isolating_runs_count.to_le_bytes());
            hasher.update(&(res.levels.len() as u32).to_le_bytes());
            hasher.update(&res.levels);

            for &idx in &res.visual_indices {
                hasher.update(&(idx as u32).to_le_bytes());
            }
            for &cp in &res.visual_codepoints {
                hasher.update(&cp.to_le_bytes());
            }
        }
    }

    hasher.digest()
}
