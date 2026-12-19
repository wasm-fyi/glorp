// TSI Partitioned Index: Active LogFile + Compacted L0/L1 IndexFiles with RoaringBitmaps

use roaring::RoaringBitmap;
use rustc_hash::FxHashMap;

pub struct IndexSegment {
    pub measurements: FxHashMap<String, RoaringBitmap>,
    pub tags: FxHashMap<String, FxHashMap<String, FxHashMap<String, RoaringBitmap>>>,
    pub series_count: usize,
}

impl IndexSegment {
    pub fn new() -> Self {
        Self {
            measurements: FxHashMap::default(),
            tags: FxHashMap::default(),
            series_count: 0,
        }
    }

    pub fn insert_series(&mut self, meas: &str, tags: &[(&str, &str)], sid: u32) {
        self.measurements
            .entry(meas.to_string())
            .or_default()
            .insert(sid);

        let meas_tags = self.tags.entry(meas.to_string()).or_default();
        for &(k, v) in tags {
            let val_map = meas_tags.entry(k.to_string()).or_default();
            val_map.entry(v.to_string()).or_default().insert(sid);
        }
        self.series_count += 1;
    }

    pub fn merge_from(&mut self, other: IndexSegment) {
        for (meas, bm) in other.measurements {
            self.measurements
                .entry(meas)
                .and_modify(|cur| *cur |= &bm)
                .or_insert(bm);
        }
        for (meas, kmap) in other.tags {
            let dst_kmap = self.tags.entry(meas).or_default();
            for (k, vmap) in kmap {
                let dst_vmap = dst_kmap.entry(k).or_default();
                for (v, bm) in vmap {
                    dst_vmap
                        .entry(v)
                        .and_modify(|cur| *cur |= &bm)
                        .or_insert(bm);
                }
            }
        }
        self.series_count += other.series_count;
    }

    pub fn measurement_bitmap(&self, meas: &str) -> Option<&RoaringBitmap> {
        self.measurements.get(meas)
    }

    pub fn tag_value_bitmap(&self, meas: &str, key: &str, val: &str) -> Option<&RoaringBitmap> {
        self.tags
            .get(meas)
            .and_then(|km| km.get(key))
            .and_then(|vm| vm.get(val))
    }

    pub fn tag_key_values(&self, meas: &str, key: &str) -> Option<&FxHashMap<String, RoaringBitmap>> {
        self.tags.get(meas).and_then(|km| km.get(key))
    }
}

pub struct TsiPartition {
    pub active_log: IndexSegment,
    pub levels: Vec<IndexSegment>,
}

impl TsiPartition {
    pub fn new() -> Self {
        Self {
            active_log: IndexSegment::new(),
            levels: Vec::new(),
        }
    }

    pub fn add_series(&mut self, meas: &str, tags: &[(&str, &str)], sid: u32) {
        self.active_log.insert_series(meas, tags, sid);
    }

    pub fn flush_log_to_level(&mut self) {
        if self.active_log.series_count == 0 {
            return;
        }
        let seg = core::mem::replace(&mut self.active_log, IndexSegment::new());
        self.levels.push(seg);
        if self.levels.len() >= 3 {
            let last = self.levels.pop().unwrap();
            let prev = self.levels.pop().unwrap();
            let mut merged = IndexSegment::new();
            merged.merge_from(prev);
            merged.merge_from(last);
            self.levels.push(merged);
        }
    }

    pub fn all_segments(&self) -> impl Iterator<Item = &IndexSegment> {
        core::iter::once(&self.active_log).chain(self.levels.iter())
    }

    pub fn union_measurement(&self, meas: &str) -> RoaringBitmap {
        let mut out = RoaringBitmap::new();
        for seg in self.all_segments() {
            if let Some(bm) = seg.measurement_bitmap(meas) {
                out |= bm;
            }
        }
        out
    }

    pub fn union_tag_eq(&self, meas: &str, key: &str, val: &str) -> RoaringBitmap {
        let mut out = RoaringBitmap::new();
        for seg in self.all_segments() {
            if let Some(bm) = seg.tag_value_bitmap(meas, key, val) {
                out |= bm;
            }
        }
        out
    }

    pub fn union_tag_prefix(&self, meas: &str, key: &str, prefix: &str) -> RoaringBitmap {
        let mut out = RoaringBitmap::new();
        for seg in self.all_segments() {
            if let Some(vm) = seg.tag_key_values(meas, key) {
                for (val, bm) in vm {
                    if val.starts_with(prefix) {
                        out |= bm;
                    }
                }
            }
        }
        out
    }
}
