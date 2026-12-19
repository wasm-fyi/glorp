use crate::card_simd::{clear_cards_simd, scan_dirty_cards_simd};
use crate::heap::*;

pub fn alloc_young(heap: &mut GcHeap, num_slots: u8, tag: u32, payload: u64) -> u32 {
    let sz = obj_size(num_slots);
    if heap.eden_top + sz > EDEN_CAP {
        minor_scavenge(heap);
        if heap.eden_top + sz > EDEN_CAP {
            major_mark_sweep(heap);
        }
    }
    let off = heap.eden_top;
    heap.eden_top += sz;
    heap.alloc_count += 1;
    let flags = pack_flags(false, false, 0, num_slots);
    heap.write_header(GEN_EDEN, off, flags, tag, payload);
    make_ref(GEN_EDEN, off)
}

fn evacuate_young(
    heap: &mut GcHeap,
    r: u32,
    surv_top: &mut usize,
    promoted_queue: &mut Vec<usize>,
) -> u32 {
    if !is_young(r) {
        return r;
    }
    let old_off = ref_off(r);
    let flags = read_u32(&heap.eden, old_off);
    if (flags & FLAG_MARKED) != 0 {
        // Already forwarded
        return read_u32(&heap.eden, old_off + 4);
    }

    let age = unpack_age(flags);
    let nslots = unpack_slots(flags);
    let sz = obj_size(nslots);
    let tag = read_u32(&heap.eden, old_off + 4);
    let payload = read_u64(&heap.eden, old_off + 8);

    // Promote to Old space if age >= TENURING_THRESHOLD or survivor is tight
    let mut new_ref = NULL_REF;
    if age >= TENURING_THRESHOLD || *surv_top + sz > SURVIVOR_CAP {
        if let Some(p_off) = heap.alloc_old_raw(nslots) {
            heap.old[p_off..p_off + sz].copy_from_slice(&heap.eden[old_off..old_off + sz]);
            write_u32(&mut heap.old, p_off, pack_flags(false, false, age, nslots));
            write_u32(&mut heap.old, p_off + 4, tag);
            write_u64(&mut heap.old, p_off + 8, payload);
            promoted_queue.push(p_off);
            heap.promoted_objs += 1;
            new_ref = make_ref(GEN_OLD, p_off);
        }
    }

    if new_ref == NULL_REF {
        let s_off = *surv_top;
        *surv_top += sz;
        heap.survivor[s_off..s_off + sz].copy_from_slice(&heap.eden[old_off..old_off + sz]);
        let new_age = age.saturating_add(1);
        write_u32(&mut heap.survivor, s_off, pack_flags(false, false, new_age, nslots));
        new_ref = make_ref(GEN_EDEN, s_off);
    }

    // Install forwarding pointer in Eden header
    write_u32(&mut heap.eden, old_off, flags | FLAG_MARKED);
    write_u32(&mut heap.eden, old_off + 4, new_ref);
    new_ref
}

pub fn minor_scavenge(heap: &mut GcHeap) {
    heap.minor_gcs += 1;
    let mut surv_top: usize = 0;
    let mut promoted_queue: Vec<usize> = Vec::with_capacity(64);
    let mut dirty_cards: Vec<usize> = Vec::with_capacity(128);

    // 1. Scan mutator roots
    for idx in 0..heap.roots.len() {
        let r = heap.roots[idx];
        if is_young(r) {
            let nr = evacuate_young(heap, r, &mut surv_top, &mut promoted_queue);
            heap.roots[idx] = nr;
        }
    }

    // 2. SIMD128 card-table scan to find cross-generational old -> young pointers
    let active_cards = (heap.old_top + CARD_SIZE - 1) >> CARD_SHIFT;
    scan_dirty_cards_simd(&heap.card_table, active_cards, &mut dirty_cards);
    heap.dirty_cards_scanned += dirty_cards.len() as u64;

    let mut re_dirty_cards: Vec<usize> = Vec::new();
    for &card in &dirty_cards {
        let first_off = heap.card_first_obj[card];
        if first_off == u32::MAX {
            continue;
        }
        let card_end = ((card + 1) << CARD_SHIFT).min(heap.old_top);
        let mut cur = first_off as usize;
        let mut still_has_young = false;

        while cur < card_end {
            let flags = read_u32(&heap.old, cur);
            let nslots = unpack_slots(flags);
            let sz = obj_size(nslots);
            if (flags & FLAG_FILLER) == 0 {
                for s in 0..(nslots as usize) {
                    let child = read_u32(&heap.old, cur + HDR_BYTES + s * 4);
                    if is_young(child) {
                        let nr = evacuate_young(heap, child, &mut surv_top, &mut promoted_queue);
                        write_u32(&mut heap.old, cur + HDR_BYTES + s * 4, nr);
                        if is_young(nr) {
                            still_has_young = true;
                        }
                    }
                }
            }
            cur += sz;
        }
        if still_has_young {
            re_dirty_cards.push(card);
        }
    }

    // Clear dirty cards via SIMD128, then re-mark cards that still point to survivor
    clear_cards_simd(&mut heap.card_table, active_cards);
    for c in re_dirty_cards {
        heap.card_table[c] = 1;
    }

    // 3. Cheney BFS scan over Survivor and newly Promoted Old objects
    let mut scan_surv: usize = 0;
    let mut scan_prom: usize = 0;
    while scan_surv < surv_top || scan_prom < promoted_queue.len() {
        while scan_surv < surv_top {
            let flags = read_u32(&heap.survivor, scan_surv);
            let nslots = unpack_slots(flags);
            let sz = obj_size(nslots);
            for s in 0..(nslots as usize) {
                let child = read_u32(&heap.survivor, scan_surv + HDR_BYTES + s * 4);
                if is_young(child) {
                    let nr = evacuate_young(heap, child, &mut surv_top, &mut promoted_queue);
                    write_u32(&mut heap.survivor, scan_surv + HDR_BYTES + s * 4, nr);
                }
            }
            scan_surv += sz;
        }
        while scan_prom < promoted_queue.len() {
            let p_off = promoted_queue[scan_prom];
            scan_prom += 1;
            let flags = read_u32(&heap.old, p_off);
            let nslots = unpack_slots(flags);
            let mut has_young = false;
            for s in 0..(nslots as usize) {
                let child = read_u32(&heap.old, p_off + HDR_BYTES + s * 4);
                if is_young(child) {
                    let nr = evacuate_young(heap, child, &mut surv_top, &mut promoted_queue);
                    write_u32(&mut heap.old, p_off + HDR_BYTES + s * 4, nr);
                    if is_young(nr) {
                        has_young = true;
                    }
                }
            }
            if has_young {
                heap.card_table[p_off >> CARD_SHIFT] = 1;
            }
        }
    }

    // Swap survivor -> eden in bulk
    heap.eden[..surv_top].copy_from_slice(&heap.survivor[..surv_top]);
    heap.eden_top = surv_top;

    // Trigger major old-gen mark-sweep if old space exceeds 75%
    if heap.old_top > (OLD_CAP * 3) / 4 {
        major_mark_sweep(heap);
    }
}

pub fn major_mark_sweep(heap: &mut GcHeap) {
    heap.major_gcs += 1;
    let mut worklist: Vec<u32> = Vec::with_capacity(256);

    for &r in &heap.roots {
        if r != NULL_REF {
            worklist.push(r);
        }
    }

    while let Some(r) = worklist.pop() {
        let off = ref_off(r);
        let (flags, nslots) = if is_young(r) {
            let f = read_u32(&heap.eden, off);
            if (f & FLAG_MARKED) != 0 {
                continue;
            }
            write_u32(&mut heap.eden, off, f | FLAG_MARKED);
            (f, unpack_slots(f))
        } else {
            let f = read_u32(&heap.old, off);
            if (f & FLAG_MARKED) != 0 {
                continue;
            }
            write_u32(&mut heap.old, off, f | FLAG_MARKED);
            (f, unpack_slots(f))
        };

        if (flags & FLAG_FILLER) == 0 {
            for s in 0..(nslots as usize) {
                let child = heap.read_slot(r, s);
                if child != NULL_REF {
                    worklist.push(child);
                }
            }
        }
    }

    // Clear young mark bits
    let mut y = 0usize;
    while y < heap.eden_top {
        let f = read_u32(&heap.eden, y);
        write_u32(&mut heap.eden, y, f & !FLAG_MARKED);
        y += obj_size(unpack_slots(f));
    }

    // Sweep Old space: rebuild free lists for unmarked non-filler objects
    for fl in &mut heap.old_free_lists {
        fl.clear();
    }
    heap.live_old_bytes = 0;

    let mut cur = 0usize;
    while cur < heap.old_top {
        let f = read_u32(&heap.old, cur);
        let nslots = unpack_slots(f);
        let sz = obj_size(nslots);
        if (f & FLAG_MARKED) != 0 {
            write_u32(&mut heap.old, cur, f & !FLAG_MARKED);
            heap.live_old_bytes += sz;
        } else if (f & FLAG_FILLER) == 0 {
            write_u32(&mut heap.old, cur, pack_flags(false, true, 0, nslots));
            let class_idx = (sz - HDR_BYTES) / 8;
            if class_idx < heap.old_free_lists.len() {
                heap.old_free_lists[class_idx].push(cur as u32);
            }
        }
        cur += sz;
    }
}
