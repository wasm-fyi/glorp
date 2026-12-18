use xxhash_rust::xxh3::xxh3_64;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub struct SymId(pub u32);

pub const SYM_NONE: SymId = SymId(0);

const STR_POOL_CAP: usize = 65536;
const SYM_CAP: usize = 2048;
const BUCKET_CAP: usize = 4096; // Power of 2, > 2 * SYM_CAP

#[derive(Clone, Copy)]
struct SymEntry {
    off: u32,
    len: u16,
    hash: u64,
}

pub struct Interner {
    pool: [u8; STR_POOL_CAP],
    pool_len: usize,
    entries: [SymEntry; SYM_CAP],
    entry_len: usize,
    buckets: [u32; BUCKET_CAP],
    // Pre-interned well-known preprocessor symbols
    pub sym_define: SymId,
    pub sym_undef: SymId,
    pub sym_if: SymId,
    pub sym_ifdef: SymId,
    pub sym_ifndef: SymId,
    pub sym_elif: SymId,
    pub sym_else: SymId,
    pub sym_endif: SymId,
    pub sym_include: SymId,
    pub sym_pragma: SymId,
    pub sym_line: SymId,
    pub sym_error: SymId,
    pub sym_defined: SymId,
    pub sym_va_args: SymId,
    pub sym_dunder_line: SymId,
    pub sym_dunder_counter: SymId,
    pub sym_stdc_version: SymId,
}

impl Interner {
    pub const fn new_uninit() -> Self {
        Self {
            pool: [0; STR_POOL_CAP],
            pool_len: 0,
            entries: [SymEntry { off: 0, len: 0, hash: 0 }; SYM_CAP],
            entry_len: 0,
            buckets: [0; BUCKET_CAP],
            sym_define: SYM_NONE,
            sym_undef: SYM_NONE,
            sym_if: SYM_NONE,
            sym_ifdef: SYM_NONE,
            sym_ifndef: SYM_NONE,
            sym_elif: SYM_NONE,
            sym_else: SYM_NONE,
            sym_endif: SYM_NONE,
            sym_include: SYM_NONE,
            sym_pragma: SYM_NONE,
            sym_line: SYM_NONE,
            sym_error: SYM_NONE,
            sym_defined: SYM_NONE,
            sym_va_args: SYM_NONE,
            sym_dunder_line: SYM_NONE,
            sym_dunder_counter: SYM_NONE,
            sym_stdc_version: SYM_NONE,
        }
    }

    pub fn reset(&mut self) {
        self.pool_len = 0;
        self.entry_len = 1; // Reserve SymId(0) as SYM_NONE
        self.entries[0] = SymEntry { off: 0, len: 0, hash: 0 };
        let mut i = 0;
        while i < BUCKET_CAP {
            self.buckets[i] = 0;
            i += 1;
        }
        self.sym_define = self.intern(b"define");
        self.sym_undef = self.intern(b"undef");
        self.sym_if = self.intern(b"if");
        self.sym_ifdef = self.intern(b"ifdef");
        self.sym_ifndef = self.intern(b"ifndef");
        self.sym_elif = self.intern(b"elif");
        self.sym_else = self.intern(b"else");
        self.sym_endif = self.intern(b"endif");
        self.sym_include = self.intern(b"include");
        self.sym_pragma = self.intern(b"pragma");
        self.sym_line = self.intern(b"line");
        self.sym_error = self.intern(b"error");
        self.sym_defined = self.intern(b"defined");
        self.sym_va_args = self.intern(b"__VA_ARGS__");
        self.sym_dunder_line = self.intern(b"__LINE__");
        self.sym_dunder_counter = self.intern(b"__COUNTER__");
        self.sym_stdc_version = self.intern(b"__STDC_VERSION__");
    }

    pub fn intern(&mut self, bytes: &[u8]) -> SymId {
        let hash = xxh3_64(bytes);
        let mask = BUCKET_CAP - 1;
        let mut slot = (hash as usize) & mask;
        loop {
            let idx = self.buckets[slot];
            if idx == 0 {
                break;
            }
            let e = self.entries[idx as usize];
            if e.hash == hash && (e.len as usize) == bytes.len() {
                let start = e.off as usize;
                if &self.pool[start..start + bytes.len()] == bytes {
                    return SymId(idx);
                }
            }
            slot = (slot + 1) & mask;
        }

        if self.entry_len >= SYM_CAP || self.pool_len + bytes.len() > STR_POOL_CAP {
            return SYM_NONE;
        }

        let id = self.entry_len as u32;
        let start = self.pool_len;
        let mut i = 0;
        while i < bytes.len() {
            self.pool[start + i] = bytes[i];
            i += 1;
        }
        self.pool_len += bytes.len();
        self.entries[id as usize] = SymEntry {
            off: start as u32,
            len: bytes.len() as u16,
            hash,
        };
        self.entry_len += 1;
        self.buckets[slot] = id;
        SymId(id)
    }

    #[inline]
    pub fn resolve(&self, id: SymId) -> &[u8] {
        if id.0 as usize >= self.entry_len {
            return b"";
        }
        let e = self.entries[id.0 as usize];
        let start = e.off as usize;
        &self.pool[start..start + (e.len as usize)]
    }

    #[inline]
    pub fn hash_of(&self, id: SymId) -> u64 {
        if id.0 as usize >= self.entry_len {
            return 0;
        }
        self.entries[id.0 as usize].hash
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.entry_len
    }
}
