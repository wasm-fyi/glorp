use xxhash_rust::xxh64::xxh64;

#[repr(C)]
#[derive(Copy, Clone)]
pub struct ObjDesc {
    pub kind: i32,
    pub a: i32,
    pub b: i32,
}

#[link(wasm_import_module = "dart_gc_rt")]
extern "C" {
    fn dart_run_isolate_pipeline(desc_ptr: *const ObjDesc, n_shapes: i32, n_ints: i32) -> i64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc: u64 = 0x4441525449534Fu64;
    let mut state: u64 = 0x9E3779B97F4A7C15u64;

    for round in 0..8u32 {
        let n_shapes = 32 + (round as usize) * 8;
        let n_ints = 24 + (round as usize) * 4;
        let mut descs = [ObjDesc { kind: 0, a: 0, b: 0 }; 192];

        let mut expected_b: i64 = 101;
        let mut expected_c: i64 = 0;

        for i in 0..n_shapes {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let k = ((state >> 32) & 1) as i32;
            let a = (((state >> 16) % 25) + 1) as i32;
            let b = (((state >> 48) % 30) + 1) as i32;
            descs[i] = ObjDesc { kind: k, a, b };
            if k == 0 {
                expected_b += 3i64 * (a as i64) * (a as i64);
            } else {
                expected_b += (a as i64) * (b as i64);
            }
        }
        for j in 0..n_ints {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let v = (((state >> 20) % 40) + 1) as i32;
            descs[n_shapes + j] = ObjDesc { kind: 2, a: v, b: 0 };
            let r = (v as i64) + 1;
            expected_c += 3i64 * r * r;
        }

        let expected = expected_b.wrapping_mul(1099511628211i64) ^ expected_c;
        let got = unsafe {
            dart_run_isolate_pipeline(descs.as_ptr(), n_shapes as i32, n_ints as i32)
        };
        if got != expected {
            return 0xBAD0000000000000u64 | (round as u64);
        }
        acc = xxh64(&got.to_le_bytes(), acc ^ (round as u64));
    }

    acc
}
