#![no_std]

extern crate alloc;

mod alloc_bump;
mod lexer;
mod macro_matcher;
mod tokens;

use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use lexer::lex_token_trees;
use macro_matcher::{collect_macro_arms, expand_template, match_pattern};
use tokens::{Delimiter, LitKind, Spacing, TokenTree};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

const RUST_CORPUS: &[&str] = &[
    r####"
/// Doc comment with nested /* outer /* inner */ block */ comment
pub struct ArmorSpan<'a, 'b: 'a, const N: usize> {
    pub r#type: &'a str,
    pub r#match: &'b [u8; N],
    pub marker: char,
}

impl<'a, 'b: 'a, const N: usize> ArmorSpan<'a, 'b, N> {
    pub fn find_quote(&self) -> (char, &'static str, &'static str) {
        let ch = '\'';
        let esc = '\u{1f980}';
        let raw1 = r#"hello "world" inside raw"#;
        let raw3 = r###"nested "## quotes "###;
        let bytes = br##"byte\raw"##;
        'outer: loop {
            if bytes.len() > 0 && ch != esc {
                break 'outer (ch, raw1, raw3);
            }
        }
    }
}
"####,
    r####"
macro_rules! route_table {
    ($name:ident => [$($code:literal : $handler:expr),*]) => {
        pub fn $name(status: u16) -> u64 {
            let tup = (10u32, 20u32);
            tup.0 as u64 + tup.1 as u64 + status as u64
        }
    };
}

route_table!(dispatch_http => [200 : handle_ok, 404 : handle_missing, 503 : handle_retry]);
"####,
];

#[inline(never)]
fn hash_token_tree(tree: &[TokenTree], hasher: &mut Xxh64) -> (u32, u32) {
    let mut nodes = 0u32;
    let mut groups = 0u32;
    for tt in tree {
        nodes += 1;
        match tt {
            TokenTree::Group { delimiter, stream, closed_cleanly } => {
                groups += 1;
                let d: u8 = match delimiter {
                    Delimiter::Parenthesis => 1,
                    Delimiter::Bracket => 2,
                    Delimiter::Brace => 3,
                };
                hasher.update(&[0x10, d, *closed_cleanly as u8]);
                let (sn, sg) = hash_token_tree(stream, hasher);
                nodes += sn;
                groups += sg;
            }
            TokenTree::Ident { name, is_raw } => {
                hasher.update(&[0x20, *is_raw as u8]);
                hasher.update(&(name.len() as u32).to_le_bytes());
                hasher.update(name.as_bytes());
            }
            TokenTree::Lifetime { name } => {
                hasher.update(&[0x30]);
                hasher.update(&(name.len() as u32).to_le_bytes());
                hasher.update(name.as_bytes());
            }
            TokenTree::Punct { ch, spacing } => {
                let sp = if *spacing == Spacing::Joint { 1u8 } else { 0u8 };
                hasher.update(&[0x40, *ch as u8, sp]);
            }
            TokenTree::Literal { kind, text } => {
                let (tag, extra): (u8, u8) = match kind {
                    LitKind::Str => (1, 0),
                    LitKind::RawStr(h) => (2, *h),
                    LitKind::Byte => (3, 0),
                    LitKind::ByteStr => (4, 0),
                    LitKind::RawByteStr(h) => (5, *h),
                    LitKind::CStr => (6, 0),
                    LitKind::RawCStr(h) => (7, *h),
                    LitKind::Char => (8, 0),
                    LitKind::Int => (9, 0),
                    LitKind::Float => (10, 0),
                };
                hasher.update(&[0x50, tag, extra]);
                hasher.update(&(text.len() as u32).to_le_bytes());
                hasher.update(text.as_bytes());
            }
        }
    }
    (nodes, groups)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x5255535454544c58);

    // Dynamic dispatch table to exercise reference-types table/call_indirect
    let hash_fns: [fn(&[TokenTree], &mut Xxh64) -> (u32, u32); 1] = [hash_token_tree];

    for _round in 0..8u32 {
        for &src in RUST_CORPUS {
            let res = lex_token_trees(src);
            hasher.update(&res.delim_errors.to_le_bytes());
            hasher.update(&res.lex_errors.to_le_bytes());
            hasher.update(&res.doc_comments.to_le_bytes());
            let (n, g) = hash_fns[0](&res.tree, &mut hasher);
            hasher.update(&n.to_le_bytes());
            hasher.update(&g.to_le_bytes());

            // Find macro_rules! definition & invocation
            let mut arms = alloc::vec::Vec::new();
            for i in 0..res.tree.len() {
                if let TokenTree::Group { delimiter: Delimiter::Brace, stream, .. } = &res.tree[i] {
                    let collected = collect_macro_arms(stream);
                    if !collected.is_empty() {
                        arms = collected;
                    }
                }
                if let TokenTree::Group { delimiter: Delimiter::Parenthesis, stream: call_args, .. } = &res.tree[i] {
                    if i >= 2 && matches!(&res.tree[i - 1], TokenTree::Punct { ch: '!', .. }) {
                        for arm in &arms {
                            if let Some(bindings) = match_pattern(arm.pat, call_args) {
                                let expanded = expand_template(arm.tmpl, &bindings);
                                let (en, eg) = hash_fns[0](&expanded, &mut hasher);
                                hasher.update(&en.to_le_bytes());
                                hasher.update(&eg.to_le_bytes());
                            }
                        }
                    }
                }
            }
        }
    }

    hasher.digest()
}
