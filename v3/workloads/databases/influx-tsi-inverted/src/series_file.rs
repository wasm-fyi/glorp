// Memory64 Series File Manager + Series ID Dedup Table

use roaring::RoaringBitmap;
use rustc_hash::FxHashMap;
use xxhash_rust::xxh3::xxh3_64;

#[link(wasm_import_module = "series64")]
extern "C" {
    fn sfile_reset();
    fn sfile_append_record(sid: i64, meas_h: i64, tag_fp: i64, epoch: i32) -> i64;
    fn sfile_get_series_id(off: i64) -> i64;
    fn sfile_get_tag_fp(off: i64) -> i64;
    fn sfile_mark_tombstone(off: i64);
    fn sfile_scan_live_digest() -> i64;
}

pub struct SeriesFile {
    pub key_to_id: FxHashMap<u64, u32>,
    pub id_to_offset: Vec<i64>,
    pub id_to_fp: Vec<u64>,
    pub tombstones: RoaringBitmap,
    pub next_id: u32,
}

impl SeriesFile {
    pub fn new() -> Self {
        unsafe {
            sfile_reset();
        }
        Self {
            key_to_id: FxHashMap::default(),
            id_to_offset: vec![0], // 1-based series IDs (0 unused)
            id_to_fp: vec![0],
            tombstones: RoaringBitmap::new(),
            next_id: 1,
        }
    }

    pub fn create_or_get_series(
        &mut self,
        meas: &str,
        tags: &[(&str, &str)],
        epoch: i32,
    ) -> (u32, bool) {
        let meas_h = xxh3_64(meas.as_bytes());
        let mut fp = meas_h;
        for (k, v) in tags {
            fp ^= xxh3_64(k.as_bytes()).rotate_left(13);
            fp = fp.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ xxh3_64(v.as_bytes());
        }

        if let Some(&existing_id) = self.key_to_id.get(&fp) {
            return (existing_id, false);
        }

        let sid = self.next_id;
        self.next_id += 1;
        let off = unsafe { sfile_append_record(sid as i64, meas_h as i64, fp as i64, epoch) };
        self.key_to_id.insert(fp, sid);
        self.id_to_offset.push(off);
        self.id_to_fp.push(fp);
        (sid, true)
    }

    pub fn delete_series(&mut self, sid: u32) {
        if (sid as usize) < self.id_to_offset.len() && !self.tombstones.contains(sid) {
            self.tombstones.insert(sid);
            unsafe {
                sfile_mark_tombstone(self.id_to_offset[sid as usize]);
            }
        }
    }

    pub fn verify_offset(&self, sid: u32) -> u64 {
        let off = self.id_to_offset[sid as usize];
        let stored_sid = unsafe { sfile_get_series_id(off) as u32 };
        let stored_fp = unsafe { sfile_get_tag_fp(off) as u64 };
        debug_assert_eq!(stored_sid, sid);
        stored_fp
    }

    pub fn live_mem64_digest(&self) -> u64 {
        unsafe { sfile_scan_live_digest() as u64 }
    }
}
