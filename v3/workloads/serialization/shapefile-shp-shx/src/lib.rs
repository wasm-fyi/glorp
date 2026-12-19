mod shapefile;

use crc32fast::Hasher as Crc32Hasher;
use shapefile::{decode_polygons, encode_polygons, ring_signed_area, BBox, Point2D, PolygonRecord};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "shp_rt")]
extern "C" {
    fn shp64_reset();
    fn shp64_upload(src32: *const u8, len: u32, dst64: u64);
    fn shp64_clone(dst64: u64, src64: u64, len: u32);
    fn shp64_validate_pair(shp_off: u64, shp_len: u32, shx_off: u64, shx_len: u32) -> u64;
}

fn make_ring(cx: f64, cy: f64, rx: f64, ry: f64, n: usize, clockwise: bool, phase: f64) -> Vec<Point2D> {
    let mut pts = Vec::with_capacity(n + 1);
    for i in 0..n {
        let t = if clockwise {
            -(i as f64) * core::f64::consts::TAU / (n as f64) + phase
        } else {
            (i as f64) * core::f64::consts::TAU / (n as f64) + phase
        };
        let wobble = 1.0 + 0.12 * ((i % 3) as f64 - 1.0);
        pts.push(Point2D {
            x: cx + rx * wobble * t.cos(),
            y: cy + ry * wobble * t.sin(),
        });
    }
    pts.push(pts[0]);
    pts
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { shp64_reset(); }

    let mut records = Vec::with_capacity(16);
    for i in 0..16 {
        let cx = ((i % 4) as f64) * 25.0 - 37.5;
        let cy = ((i / 4) as f64) * 20.0 - 30.0;
        let outer = make_ring(cx, cy, 8.5 + (i % 3) as f64, 7.0, 10, true, (i as f64) * 0.15);
        let hole = make_ring(cx + 0.5, cy - 0.5, 2.5, 2.0, 6, false, 0.2);

        // Enforce ESRI CW outer / CCW inner ring orientation
        if ring_signed_area(&outer) >= 0.0 || ring_signed_area(&hole) <= 0.0 {
            return 0xbad0_0001;
        }

        let mut bbox = BBox::empty();
        for &p in &outer {
            bbox.expand(p);
        }
        let mut points = Vec::with_capacity(outer.len() + hole.len());
        let parts = vec![0i32, outer.len() as i32];
        points.extend_from_slice(&outer);
        points.extend_from_slice(&hole);

        records.push(PolygonRecord {
            record_number: (i + 1) as i32,
            bbox,
            parts,
            points,
        });
    }

    let (shp, shx, _) = encode_polygons(&records);

    // Upload into memory64 and bulk-copy to second arena slice
    let shp_off = 0u64;
    let shx_off = 65536u64;
    let shp_clone_off = 131072u64;
    let shx_clone_off = 196608u64;

    unsafe {
        shp64_upload(shp.as_ptr(), shp.len() as u32, shp_off);
        shp64_upload(shx.as_ptr(), shx.len() as u32, shx_off);
        shp64_clone(shp_clone_off, shp_off, shp.len() as u32);
        shp64_clone(shx_clone_off, shx_off, shx.len() as u32);
    }

    let v_ok = unsafe {
        shp64_validate_pair(shp_clone_off, shp.len() as u32, shx_clone_off, shx.len() as u32)
    };
    if (v_ok >> 56) != 0 {
        return 0xbad0_0002;
    }

    let decoded = decode_polygons(&shp, &shx).expect("valid shapefile");
    if decoded != records {
        return 0xbad0_0003;
    }

    let mut crc = Crc32Hasher::new();
    crc.update(&shp);
    crc.update(&shx);
    let mut acc = v_ok ^ ((crc.finalize() as u64) << 16) ^ xxh64(&shp, 9994) ^ xxh64(&shx, 1000);

    // Negative test 1: bad FileCode -> $exn_bad_filecode (status tag 1)
    let mut bad_shp = shp.clone();
    bad_shp[3] ^= 0x01;
    unsafe {
        shp64_upload(bad_shp.as_ptr(), bad_shp.len() as u32, shp_clone_off);
    }
    let e1 = unsafe { shp64_validate_pair(shp_clone_off, bad_shp.len() as u32, shx_clone_off, shx.len() as u32) };
    if (e1 >> 56) != 1 {
        return 0xbad0_0004;
    }
    acc = acc.wrapping_mul(1099511628211) ^ e1;

    // Negative test 2: .shx content-length mismatch -> $exn_shx_mismatch (status tag 2)
    let mut bad_shx = shx.clone();
    bad_shx[107] ^= 0x04;
    unsafe {
        shp64_upload(bad_shx.as_ptr(), bad_shx.len() as u32, shx_clone_off);
    }
    let e2 = unsafe { shp64_validate_pair(shp_off, shp.len() as u32, shx_clone_off, bad_shx.len() as u32) };
    if (e2 >> 56) != 2 {
        return 0xbad0_0005;
    }
    acc = acc.wrapping_mul(1099511628211) ^ e2;

    // Negative test 3: inverted polygon record bbox -> $exn_bbox_violation (status tag 3)
    let mut bad_bbox_shp = shp;
    let xmin_bytes = 999.0f64.to_le_bytes();
    bad_bbox_shp[112..120].copy_from_slice(&xmin_bytes);
    unsafe {
        shp64_upload(bad_bbox_shp.as_ptr(), bad_bbox_shp.len() as u32, shp_clone_off);
    }
    let e3 = unsafe { shp64_validate_pair(shp_clone_off, bad_bbox_shp.len() as u32, shx_off, shx.len() as u32) };
    if (e3 >> 56) != 3 {
        return 0xbad0_0006;
    }
    acc ^ e3
}
