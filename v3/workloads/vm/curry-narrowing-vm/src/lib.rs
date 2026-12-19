use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "curry_gc_rt")]
extern "C" {
    fn curry_run_suite_v3(
        arr_ptr: *const i32,
        arr_len: i32,
        peano_k: i32,
        take_k: i32,
        out_stats: *mut i32,
    ) -> u64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let inputs: [[i32; 5]; 3] = [
        [4, 1, 3, 2, 5],
        [9, 2, 7, 5, 1],
        [10, 3, 8, 6, 4],
    ];
    let peano_ks: [i32; 3] = [6, 8, 10];
    let take_ks: [i32; 3] = [10, 14, 18];

    let mut acc: u64 = 0x4355525259564Du64;
    let mut fail_mask: u32 = 0;

    for i in 0..3 {
        let mut stats = [0i32; 3];
        let h = unsafe {
            curry_run_suite_v3(
                inputs[i].as_ptr(),
                inputs[i].len() as i32,
                peano_ks[i],
                take_ks[i],
                stats.as_mut_ptr(),
            )
        };
        // Expected solutions:
        //   append(5 elems) = 6
        //   peano_add(k) = k + 1
        //   perm_sort(5 unique elems) = 1
        //   fibs take = 1
        //   residuation = 1
        // Total = 6 + (k + 1) + 3 = k + 10
        if stats[0] != peano_ks[i] + 10 || stats[1] <= 0 || stats[2] != 1 {
            fail_mask |= 1u32 << i;
        }
        let mut buf = [0u8; 20];
        buf[0..8].copy_from_slice(&h.to_le_bytes());
        buf[8..12].copy_from_slice(&stats[0].to_le_bytes());
        buf[12..16].copy_from_slice(&stats[1].to_le_bytes());
        buf[16..20].copy_from_slice(&stats[2].to_le_bytes());
        acc = xxh64(&buf, acc ^ (i as u64));
    }

    if fail_mask != 0 {
        return 0xBAD0000000000000u64 | (fail_mask as u64);
    }
    acc
}
