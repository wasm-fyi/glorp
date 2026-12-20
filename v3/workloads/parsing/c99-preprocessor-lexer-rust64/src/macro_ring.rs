use crate::intern::{SymId, SYM_NONE};
use crate::lexer::{TokFlags, Token};

/// Prosser's HideSet: tracks which macro SymIds are currently active on the expansion stack
/// so self-referential macros (C99 §6.10.3.4) are painted blue and never infinitely recurse.
#[derive(Clone, Copy, Default)]
pub struct HideSet {
    syms: [SymId; 8],
    len: u8,
}

impl HideSet {
    pub const EMPTY: HideSet = HideSet {
        syms: [SYM_NONE; 8],
        len: 0,
    };

    #[inline]
    pub fn contains(&self, sym: SymId) -> bool {
        let mut i = 0usize;
        while i < self.len as usize {
            if self.syms[i] == sym {
                return true;
            }
            i += 1;
        }
        false
    }

    #[inline]
    pub fn insert(&mut self, sym: SymId) {
        if !self.contains(sym) && (self.len as usize) < self.syms.len() {
            self.syms[self.len as usize] = sym;
            self.len += 1;
        }
    }

    #[inline]
    pub fn union_with(&self, other: &HideSet) -> HideSet {
        let mut out = *self;
        let mut i = 0usize;
        while i < other.len as usize {
            out.insert(other.syms[i]);
            i += 1;
        }
        out
    }
}

#[derive(Clone, Copy)]
pub struct RingItem {
    pub tok: Token,
    pub hide: HideSet,
}

impl RingItem {
    pub const EMPTY: RingItem = RingItem {
        tok: Token::EOF,
        hide: HideSet::EMPTY,
    };
}

/// Circular Macro-Expansion Token Ring Buffer supporting O(1) push-front (for macro
/// replacement-list splicing), push-back (for lexed source tokens), and pop-front.
pub const RING_CAP: usize = 8192; // power of 2
const RING_MASK: usize = RING_CAP - 1;

pub struct TokenRing {
    buf: [RingItem; RING_CAP],
    head: usize,
    tail: usize,
    len: usize,
}

impl TokenRing {
    pub const fn new_uninit() -> Self {
        Self {
            buf: [RingItem::EMPTY; RING_CAP],
            head: 0,
            tail: 0,
            len: 0,
        }
    }

    pub fn clear(&mut self) {
        self.head = 0;
        self.tail = 0;
        self.len = 0;
    }

    #[inline]
    pub fn push_back(&mut self, item: RingItem) -> bool {
        if self.len >= RING_CAP {
            return false;
        }
        self.buf[self.tail] = item;
        self.tail = (self.tail + 1) & RING_MASK;
        self.len += 1;
        true
    }

    #[inline]
    pub fn push_front(&mut self, item: RingItem) -> bool {
        if self.len >= RING_CAP {
            return false;
        }
        self.head = (self.head.wrapping_sub(1)) & RING_MASK;
        self.buf[self.head] = item;
        self.len += 1;
        true
    }

    /// Splice a slice of replacement tokens onto the front of the ring in exact order
    pub fn prepend_slice(&mut self, items: &[RingItem]) -> bool {
        if self.len + items.len() > RING_CAP {
            return false;
        }
        let mut i = items.len();
        while i > 0 {
            i -= 1;
            self.push_front(items[i]);
        }
        true
    }

    #[inline]
    pub fn pop_front(&mut self) -> Option<RingItem> {
        if self.len == 0 {
            return None;
        }
        let item = self.buf[self.head];
        self.head = (self.head + 1) & RING_MASK;
        self.len -= 1;
        Some(item)
    }

    #[inline]
    pub fn peek_front(&self) -> Option<RingItem> {
        if self.len == 0 {
            None
        } else {
            Some(self.buf[self.head])
        }
    }
}

pub const MAX_MACROS: usize = 256;
pub const MAX_MACRO_PARAMS: usize = 12;
pub const MACRO_BODY_POOL_CAP: usize = 4096;

#[derive(Clone, Copy)]
pub struct MacroDef {
    pub name: SymId,
    pub active: bool,
    pub is_func: bool,
    pub is_variadic: bool,
    pub params: [SymId; MAX_MACRO_PARAMS],
    pub param_count: u8,
    pub body_off: u16,
    pub body_len: u16,
}

impl MacroDef {
    pub const EMPTY: MacroDef = MacroDef {
        name: SYM_NONE,
        active: false,
        is_func: false,
        is_variadic: false,
        params: [SYM_NONE; MAX_MACRO_PARAMS],
        param_count: 0,
        body_off: 0,
        body_len: 0,
    };

    pub fn find_param(&self, sym: SymId) -> Option<usize> {
        let mut i = 0usize;
        while i < self.param_count as usize {
            if self.params[i] == sym {
                return Some(i);
            }
            i += 1;
        }
        None
    }
}

pub struct MacroTable {
    defs: [MacroDef; MAX_MACROS],
    count: usize,
    body_pool: [Token; MACRO_BODY_POOL_CAP],
    body_len: usize,
}

impl MacroTable {
    pub const fn new_uninit() -> Self {
        Self {
            defs: [MacroDef::EMPTY; MAX_MACROS],
            count: 0,
            body_pool: [Token::EOF; MACRO_BODY_POOL_CAP],
            body_len: 0,
        }
    }

    pub fn reset(&mut self) {
        self.count = 0;
        self.body_len = 0;
    }

    pub fn define(
        &mut self,
        name: SymId,
        is_func: bool,
        is_variadic: bool,
        params: &[SymId],
        body: &[Token],
    ) -> bool {
        if self.body_len + body.len() > MACRO_BODY_POOL_CAP {
            return false;
        }
        let body_off = self.body_len as u16;
        let mut i = 0usize;
        while i < body.len() {
            let mut t = body[i];
            t.flags.remove(TokFlags::BOL);
            self.body_pool[self.body_len] = t;
            self.body_len += 1;
            i += 1;
        }

        let mut p_arr = [SYM_NONE; MAX_MACRO_PARAMS];
        let p_cnt = params.len().min(MAX_MACRO_PARAMS);
        let mut j = 0usize;
        while j < p_cnt {
            p_arr[j] = params[j];
            j += 1;
        }

        let def = MacroDef {
            name,
            active: true,
            is_func,
            is_variadic,
            params: p_arr,
            param_count: p_cnt as u8,
            body_off,
            body_len: body.len() as u16,
        };

        // Overwrite existing entry if present
        let mut k = 0usize;
        while k < self.count {
            if self.defs[k].name == name {
                self.defs[k] = def;
                return true;
            }
            k += 1;
        }
        if self.count >= MAX_MACROS {
            return false;
        }
        self.defs[self.count] = def;
        self.count += 1;
        true
    }

    pub fn undef(&mut self, name: SymId) {
        let mut k = 0usize;
        while k < self.count {
            if self.defs[k].name == name {
                self.defs[k].active = false;
                return;
            }
            k += 1;
        }
    }

    #[inline]
    pub fn get(&self, name: SymId) -> Option<MacroDef> {
        let mut k = 0usize;
        while k < self.count {
            if self.defs[k].name == name && self.defs[k].active {
                return Some(self.defs[k]);
            }
            k += 1;
        }
        None
    }

    #[inline]
    pub fn body_slice(&self, def: &MacroDef) -> &[Token] {
        let start = def.body_off as usize;
        &self.body_pool[start..start + (def.body_len as usize)]
    }

    #[inline]
    pub fn active_count(&self) -> usize {
        let mut c = 0usize;
        let mut k = 0usize;
        while k < self.count {
            if self.defs[k].active {
                c += 1;
            }
            k += 1;
        }
        c
    }
}
