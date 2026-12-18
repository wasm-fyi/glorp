use roaring::RoaringBitmap;
use rustc_hash::FxHashMap;

#[inline]
pub fn pack_trigram(b: &[u8]) -> u32 {
    ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | (b[2] as u32)
}

pub struct TrigramPosting {
    pub docs: RoaringBitmap,
    pub positions: Vec<(u32, u16)>,
}

pub struct TrigramIndex {
    pub docs: Vec<String>,
    pub map: FxHashMap<u32, TrigramPosting>,
}

pub enum QueryPlan<'a> {
    Literal(&'a str),
    And(Vec<QueryPlan<'a>>),
    Or(Vec<QueryPlan<'a>>),
}

impl TrigramIndex {
    pub fn build(docs: Vec<String>) -> Self {
        let mut map: FxHashMap<u32, TrigramPosting> = FxHashMap::default();
        for (doc_id, text) in docs.iter().enumerate() {
            let bytes = text.as_bytes();
            if bytes.len() < 3 {
                continue;
            }
            let did = doc_id as u32;
            for pos in 0..=bytes.len() - 3 {
                let tri = pack_trigram(&bytes[pos..pos + 3]);
                let entry = map.entry(tri).or_insert_with(|| TrigramPosting {
                    docs: RoaringBitmap::new(),
                    positions: Vec::new(),
                });
                entry.docs.insert(did);
                entry.positions.push((did, pos as u16));
            }
        }
        Self { docs, map }
    }

    pub fn eval_plan(&self, plan: &QueryPlan<'_>) -> RoaringBitmap {
        match plan {
            QueryPlan::Literal(lit) => self.prefilter_literal(lit),
            QueryPlan::And(parts) => {
                let mut acc: Option<RoaringBitmap> = None;
                for p in parts {
                    let b = self.eval_plan(p);
                    acc = Some(match acc {
                        None => b,
                        Some(cur) => cur & b,
                    });
                }
                acc.unwrap_or_default()
            }
            QueryPlan::Or(parts) => {
                let mut acc = RoaringBitmap::new();
                for p in parts {
                    acc |= self.eval_plan(p);
                }
                acc
            }
        }
    }

    pub fn prefilter_literal(&self, needle: &str) -> RoaringBitmap {
        let bytes = needle.as_bytes();
        if bytes.len() < 3 {
            let mut all = RoaringBitmap::new();
            all.insert_range(0..self.docs.len() as u32);
            return all;
        }

        let mut tris: Vec<(usize, u32, usize)> = Vec::with_capacity(bytes.len() - 2);
        for off in 0..=bytes.len() - 3 {
            let tri = pack_trigram(&bytes[off..off + 3]);
            match self.map.get(&tri) {
                Some(p) => tris.push((off, tri, p.docs.len() as usize)),
                None => return RoaringBitmap::new(),
            }
        }

        // Intersect rarest trigrams first
        tris.sort_by_key(|t| t.2);
        let mut cand = self.map[&tris[0].1].docs.clone();
        for &(_, tri, _) in &tris[1..] {
            cand &= &self.map[&tri].docs;
            if cand.is_empty() {
                return cand;
            }
        }

        // Positional adjacency check on remaining candidates when needle >= 4 bytes
        if bytes.len() >= 4 && !cand.is_empty() {
            let p_first = &self.map[&pack_trigram(&bytes[0..3])].positions;
            let last_off = bytes.len() - 3;
            let p_last = &self.map[&pack_trigram(&bytes[last_off..last_off + 3])].positions;

            let mut verified = RoaringBitmap::new();
            for doc_id in cand.iter() {
                if has_positional_span(p_first, p_last, doc_id, last_off as u16) {
                    verified.insert(doc_id);
                }
            }
            return verified;
        }

        cand
    }
}

fn has_positional_span(
    first_pos: &[(u32, u16)],
    last_pos: &[(u32, u16)],
    doc_id: u32,
    delta: u16,
) -> bool {
    let start_a = first_pos.partition_point(|&(d, _)| d < doc_id);
    let start_b = last_pos.partition_point(|&(d, _)| d < doc_id);

    let mut ia = start_a;
    let mut ib = start_b;
    while ia < first_pos.len() && first_pos[ia].0 == doc_id && ib < last_pos.len() && last_pos[ib].0 == doc_id {
        let want = first_pos[ia].1 + delta;
        let got = last_pos[ib].1;
        if got == want {
            return true;
        } else if got < want {
            ib += 1;
        } else {
            ia += 1;
        }
    }
    false
}
