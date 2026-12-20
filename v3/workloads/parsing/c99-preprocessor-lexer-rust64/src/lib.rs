#![no_std]

mod corpus;
mod intern;
mod lexer;
mod macro_ring;
mod parser;
mod preproc;
mod symtab;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::Xxh3;

use crate::corpus::{TU_RING_ENGINE, TU_STATE_MACHINE, VIRTUAL_HEADERS};
use crate::intern::Interner;
use crate::parser::{AstPool, Parser};
use crate::preproc::Preprocessor;
use crate::symtab::SymTab;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct EngineState {
    interner: Interner,
    preproc: Preprocessor,
    symtab: SymTab,
    ast: AstPool,
}

impl EngineState {
    const fn new_uninit() -> Self {
        Self {
            interner: Interner::new_uninit(),
            preproc: Preprocessor::new_uninit(),
            symtab: SymTab::new_uninit(),
            ast: AstPool::new_uninit(),
        }
    }
}

static mut ENGINE: EngineState = EngineState::new_uninit();

fn run_translation_unit(state: &mut EngineState, src: &[u8], hasher: &mut Xxh3) -> bool {
    state.interner.reset();
    state.preproc.reset();
    state.symtab.reset();
    state.ast.reset();

    // Stage 1: C99 Preprocessing (line splicing, #include, #if/#elif eval, #define/#undef, #/##, blue-paint)
    state.preproc.process(src, VIRTUAL_HEADERS, &mut state.interner);
    if state.preproc.stats.errors != 0 || state.preproc.out_len == 0 {
        return false;
    }

    // Hash preprocessed token stream metadata
    let pp_stats = [
        state.preproc.out_len as u32,
        state.preproc.stats.expansions,
        state.preproc.stats.pastes,
        state.preproc.stats.stringifies,
        state.preproc.stats.if_evals,
        state.preproc.stats.includes,
        state.preproc.macros.active_count() as u32,
    ];
    for w in pp_stats {
        hasher.update(&w.to_le_bytes());
    }

    // Stage 2: Typedef-aware C99 Declaration, Statement & Pratt Expression Parser
    let tok_slice = &state.preproc.out[..state.preproc.out_len];
    let root = {
        let mut p = Parser::new(tok_slice, &mut state.symtab, &mut state.ast);
        let r = p.parse_translation_unit();
        if p.stats.errors != 0 {
            return false;
        }
        let p_stats = [
            p.stats.func_defs,
            p.stats.var_decls,
            p.stats.typedef_decls,
            p.stats.struct_defs,
            p.stats.casts,
        ];
        for w in p_stats {
            hasher.update(&w.to_le_bytes());
        }
        r
    };

    // Hash symbol table statistics & full AST structure
    let s_stats = [
        state.symtab.total_typedefs,
        state.symtab.total_vars,
        state.symtab.total_tags,
        state.symtab.shadow_events,
        state.interner.len() as u32,
        state.ast.node_len as u32,
    ];
    for w in s_stats {
        hasher.update(&w.to_le_bytes());
    }

    state.ast.hash_tree(root, &state.interner, hasher);
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let state: &mut EngineState = unsafe { &mut *core::ptr::addr_of_mut!(ENGINE) };
    let mut hasher = Xxh3::new();

    // Run 8 full preprocess + parse iterations across both rich C99 translation units
    let mut round = 0u32;
    while round < 4 {
        if !run_translation_unit(state, TU_RING_ENGINE, &mut hasher) {
            return 0xDEAD_C990_0000_0001;
        }
        // Assert key C99 preprocessor & parser invariants on TU_RING_ENGINE
        if state.preproc.stats.pastes < 6
            || state.preproc.stats.stringifies < 3
            || state.preproc.stats.if_evals < 2
            || state.preproc.stats.includes < 5
            || state.symtab.shadow_events < 1
        {
            return 0xDEAD_C990_0000_0002;
        }

        if !run_translation_unit(state, TU_STATE_MACHINE, &mut hasher) {
            return 0xDEAD_C990_0000_0003;
        }
        if state.preproc.stats.stringifies < 4 || state.preproc.stats.expansions < 15 {
            return 0xDEAD_C990_0000_0004;
        }
        round += 1;
    }

    hasher.digest()
}
