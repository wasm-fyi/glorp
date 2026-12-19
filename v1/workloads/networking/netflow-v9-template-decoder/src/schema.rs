use crate::fields::FieldDef;
use hashbrown::HashMap;
use smallvec::SmallVec;

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct TemplateKey {
    pub obs_domain: u32,
    pub template_id: u16,
    pub version: u8, // 9 or 10 (IPFIX)
}

#[derive(Clone, Debug)]
pub struct TemplateSchema {
    pub key: TemplateKey,
    pub is_options: bool,
    pub scope_count: u16,
    pub has_varlen: bool,
    pub fixed_record_len: u16,
    pub fields: SmallVec<[FieldDef; 16]>,
    pub generation: u32,
}

impl TemplateSchema {
    pub fn compile(
        key: TemplateKey,
        is_options: bool,
        scope_count: u16,
        mut fields: SmallVec<[FieldDef; 16]>,
        generation: u32,
    ) -> Self {
        let mut offset: u16 = 0;
        let mut has_varlen = false;
        for f in fields.iter_mut() {
            if f.length == 0xFFFF {
                has_varlen = true;
                f.fixed_offset = u16::MAX;
            } else {
                f.fixed_offset = offset;
                offset = offset.saturating_add(f.length);
            }
        }
        Self {
            key,
            is_options,
            scope_count,
            has_varlen,
            fixed_record_len: offset,
            fields,
            generation,
        }
    }
}

pub struct TemplateCache {
    map: HashMap<TemplateKey, TemplateSchema>,
    pub updates: u32,
    pub hits: u32,
    pub misses: u32,
}

impl TemplateCache {
    pub fn new() -> Self {
        Self {
            map: HashMap::with_capacity(64),
            updates: 0,
            hits: 0,
            misses: 0,
        }
    }

    pub fn upsert(&mut self, schema: TemplateSchema) {
        self.updates += 1;
        self.map.insert(schema.key, schema);
    }

    #[inline]
    pub fn get(&mut self, key: &TemplateKey) -> Option<&TemplateSchema> {
        if let Some(s) = self.map.get(key) {
            self.hits += 1;
            Some(s)
        } else {
            self.misses += 1;
            None
        }
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.map.len()
    }
}
