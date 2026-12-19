#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

// Scans the byte card table 16 cards at a time using Wasm SIMD128 (v128_load + u8x16_eq + u8x16_bitmask).
// Appends indices of dirty cards (non-zero bytes) into `out_dirty`.
pub fn scan_dirty_cards_simd(card_table: &[u8], num_cards: usize, out_dirty: &mut Vec<usize>) {
    out_dirty.clear();

    #[cfg(target_arch = "wasm32")]
    {
        let zero = u8x16_splat(0);
        let mut i = 0usize;
        while i + 16 <= num_cards {
            let v = unsafe { v128_load(card_table.as_ptr().add(i) as *const v128) };
            let eq_zero = u8x16_eq(v, zero);
            let clean_mask = u8x16_bitmask(eq_zero) as u32;
            let mut dirty_mask = (!clean_mask) & 0xFFFF;
            while dirty_mask != 0 {
                let bit = dirty_mask.trailing_zeros() as usize;
                out_dirty.push(i + bit);
                dirty_mask &= dirty_mask - 1;
            }
            i += 16;
        }
        while i < num_cards {
            if card_table[i] != 0 {
                out_dirty.push(i);
            }
            i += 1;
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        for (i, &c) in card_table.iter().take(num_cards).enumerate() {
            if c != 0 {
                out_dirty.push(i);
            }
        }
    }
}

pub fn clear_cards_simd(card_table: &mut [u8], num_cards: usize) {
    #[cfg(target_arch = "wasm32")]
    {
        let zero = u8x16_splat(0);
        let mut i = 0usize;
        while i + 16 <= num_cards {
            unsafe { v128_store(card_table.as_mut_ptr().add(i) as *mut v128, zero) };
            i += 16;
        }
        while i < num_cards {
            card_table[i] = 0;
            i += 1;
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        for c in card_table.iter_mut().take(num_cards) {
            *c = 0;
        }
    }
}
