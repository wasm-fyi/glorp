use crate::intern::{SymId, SYM_NONE};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum SymKind {
    Empty = 0,
    Typedef = 1,
    Var = 2,
    Func = 3,
    EnumConst = 4,
    Tag = 5,
}

#[derive(Clone, Copy)]
struct SymEntry {
    name: SymId,
    kind: SymKind,
    _scope_depth: u16,
    _type_bits: u32,
}

impl SymEntry {
    const EMPTY: SymEntry = SymEntry {
        name: SYM_NONE,
        kind: SymKind::Empty,
        _scope_depth: 0,
        _type_bits: 0,
    };
}

const SYMTAB_CAP: usize = 1024;
const MAX_SCOPES: usize = 64;

/// Lexically-scoped C99 symbol table resolving the C typedef-name grammar ambiguity
/// (including inner variable declarations shadowing outer typedef names!).
pub struct SymTab {
    entries: [SymEntry; SYMTAB_CAP],
    len: usize,
    scope_marks: [u16; MAX_SCOPES],
    depth: usize,
    pub total_typedefs: u32,
    pub total_vars: u32,
    pub total_tags: u32,
    pub shadow_events: u32,
}

impl SymTab {
    pub const fn new_uninit() -> Self {
        Self {
            entries: [SymEntry::EMPTY; SYMTAB_CAP],
            len: 0,
            scope_marks: [0; MAX_SCOPES],
            depth: 0,
            total_typedefs: 0,
            total_vars: 0,
            total_tags: 0,
            shadow_events: 0,
        }
    }

    pub fn reset(&mut self) {
        self.len = 0;
        self.depth = 0;
        self.total_typedefs = 0;
        self.total_vars = 0;
        self.total_tags = 0;
        self.shadow_events = 0;
    }

    pub fn push_scope(&mut self) {
        if self.depth < MAX_SCOPES {
            self.scope_marks[self.depth] = self.len as u16;
            self.depth += 1;
        }
    }

    pub fn pop_scope(&mut self) {
        if self.depth > 0 {
            self.depth -= 1;
            self.len = self.scope_marks[self.depth] as usize;
        }
    }

    pub fn insert(&mut self, name: SymId, kind: SymKind, type_bits: u32) {
        if name == SYM_NONE || self.len >= SYMTAB_CAP {
            return;
        }
        // Detect shadowing of an outer typedef by an inner variable/param (classic C99 test)
        if kind != SymKind::Typedef && kind != SymKind::Tag && self.is_typedef(name) {
            self.shadow_events += 1;
        }
        match kind {
            SymKind::Typedef => self.total_typedefs += 1,
            SymKind::Var | SymKind::Func => self.total_vars += 1,
            SymKind::Tag => self.total_tags += 1,
            SymKind::EnumConst | SymKind::Empty => {}
        }
        self.entries[self.len] = SymEntry {
            name,
            kind,
            _scope_depth: self.depth as u16,
            _type_bits: type_bits,
        };
        self.len += 1;
    }

    /// Lookup ordinary identifier namespace (Typedef / Var / Func / EnumConst), innermost scope first!
    #[inline]
    pub fn lookup_ordinary(&self, name: SymId) -> Option<SymKind> {
        let mut i = self.len;
        while i > 0 {
            i -= 1;
            let e = self.entries[i];
            if e.name == name && e.kind != SymKind::Tag {
                return Some(e.kind);
            }
        }
        None
    }

    /// True iff `name` resolves to a `typedef` in the current lexical scope (not shadowed by a local var!)
    #[inline]
    pub fn is_typedef(&self, name: SymId) -> bool {
        self.lookup_ordinary(name) == Some(SymKind::Typedef)
    }
}
