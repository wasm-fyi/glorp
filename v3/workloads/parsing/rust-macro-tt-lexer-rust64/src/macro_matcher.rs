use alloc::string::String;
use alloc::vec::Vec;

use crate::tokens::{Delimiter, TokenTree};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FragKind {
    Expr,
    Ty,
    Ident,
    Literal,
    Lifetime,
    Tt,
}

pub struct MacroArm<'a> {
    pub pat: &'a [TokenTree],
    pub tmpl: &'a [TokenTree],
}

pub struct Binding {
    pub name: String,
    pub tokens: Vec<TokenTree>,
}

fn parse_frag(s: &str) -> Option<FragKind> {
    match s {
        "expr" => Some(FragKind::Expr),
        "ty" => Some(FragKind::Ty),
        "ident" => Some(FragKind::Ident),
        "literal" => Some(FragKind::Literal),
        "lifetime" => Some(FragKind::Lifetime),
        "tt" => Some(FragKind::Tt),
        _ => None,
    }
}

pub fn collect_macro_arms<'a>(stream: &'a [TokenTree]) -> Vec<MacroArm<'a>> {
    let mut arms = Vec::new();
    let mut i = 0usize;
    while i + 2 < stream.len() {
        if let TokenTree::Group { stream: pat, .. } = &stream[i] {
            if matches!(stream[i + 1], TokenTree::Punct { ch: '=', .. })
                && matches!(stream[i + 2], TokenTree::Punct { ch: '>', .. })
            {
                if i + 3 < stream.len() {
                    if let TokenTree::Group { stream: tmpl, .. } = &stream[i + 3] {
                        arms.push(MacroArm { pat, tmpl });
                        i += 4;
                        if i < stream.len() && matches!(stream[i], TokenTree::Punct { ch: ';', .. }) {
                            i += 1;
                        }
                        continue;
                    }
                }
            }
        }
        i += 1;
    }
    arms
}

fn match_fragment(kind: FragKind, input: &[TokenTree], mut pos: usize) -> Option<(usize, Vec<TokenTree>)> {
    if pos >= input.len() {
        return None;
    }
    match kind {
        FragKind::Tt => Some((pos + 1, alloc::vec![input[pos].clone()])),
        FragKind::Ident => match &input[pos] {
            TokenTree::Ident { .. } => Some((pos + 1, alloc::vec![input[pos].clone()])),
            _ => None,
        },
        FragKind::Lifetime => match &input[pos] {
            TokenTree::Lifetime { .. } => Some((pos + 1, alloc::vec![input[pos].clone()])),
            _ => None,
        },
        FragKind::Literal => match &input[pos] {
            TokenTree::Literal { .. } => Some((pos + 1, alloc::vec![input[pos].clone()])),
            _ => None,
        },
        FragKind::Expr | FragKind::Ty => {
            let start = pos;
            while pos < input.len() {
                if let TokenTree::Punct { ch, .. } = input[pos] {
                    if ch == ',' || ch == ';' {
                        break;
                    }
                }
                pos += 1;
            }
            if pos == start {
                None
            } else {
                Some((pos, input[start..pos].to_vec()))
            }
        }
    }
}

pub fn match_pattern(pat: &[TokenTree], input: &[TokenTree]) -> Option<Vec<Binding>> {
    let mut bindings = Vec::new();
    let (ok, end_pos) = match_seq(pat, input, 0, &mut bindings);
    if ok && end_pos == input.len() {
        Some(bindings)
    } else {
        None
    }
}

fn match_seq(
    pat: &[TokenTree],
    input: &[TokenTree],
    mut ipos: usize,
    bindings: &mut Vec<Binding>,
) -> (bool, usize) {
    let mut p = 0usize;
    while p < pat.len() {
        // Check metavariable `$x:frag` or repetition `$(...)[sep]*`
        if matches!(pat[p], TokenTree::Punct { ch: '$', .. }) && p + 1 < pat.len() {
            if let TokenTree::Group {
                delimiter: Delimiter::Parenthesis,
                stream: inner_pat,
                ..
            } = &pat[p + 1]
            {
                let mut k = p + 2;
                let mut sep: Option<char> = None;
                if k < pat.len() {
                    if let TokenTree::Punct { ch, .. } = pat[k] {
                        if ch != '*' && ch != '+' && ch != '?' {
                            sep = Some(ch);
                            k += 1;
                        }
                    }
                }
                let rep = if k < pat.len() {
                    if let TokenTree::Punct { ch, .. } = pat[k] {
                        k += 1;
                        ch
                    } else {
                        '*'
                    }
                } else {
                    '*'
                };

                let mut reps = 0u32;
                while ipos < input.len() {
                    let saved_len = bindings.len();
                    let (ok, next_ipos) = match_seq(inner_pat, input, ipos, bindings);
                    if !ok {
                        bindings.truncate(saved_len);
                        break;
                    }
                    reps += 1;
                    ipos = next_ipos;
                    if rep == '?' {
                        break;
                    }
                    if let Some(sc) = sep {
                        if ipos < input.len() {
                            if let TokenTree::Punct { ch, .. } = input[ipos] {
                                if ch == sc {
                                    ipos += 1;
                                    continue;
                                }
                            }
                        }
                        break;
                    }
                }
                if rep == '+' && reps == 0 {
                    return (false, ipos);
                }
                p = k;
                continue;
            }

            if let TokenTree::Ident { name, .. } = &pat[p + 1] {
                if p + 3 < pat.len() && matches!(pat[p + 2], TokenTree::Punct { ch: ':', .. }) {
                    if let TokenTree::Ident { name: frag_name, .. } = &pat[p + 3] {
                        if let Some(fk) = parse_frag(frag_name) {
                            if let Some((next_i, cap)) = match_fragment(fk, input, ipos) {
                                bindings.push(Binding {
                                    name: name.clone(),
                                    tokens: cap,
                                });
                                ipos = next_i;
                                p += 4;
                                continue;
                            }
                            return (false, ipos);
                        }
                    }
                }
            }
        }

        if ipos >= input.len() {
            return (false, ipos);
        }

        match (&pat[p], &input[ipos]) {
            (
                TokenTree::Ident { name: a, is_raw: ra },
                TokenTree::Ident { name: b, is_raw: rb },
            ) if a == b && ra == rb => {
                p += 1;
                ipos += 1;
            }
            (TokenTree::Punct { ch: a, .. }, TokenTree::Punct { ch: b, .. }) if a == b => {
                p += 1;
                ipos += 1;
            }
            (
                TokenTree::Group { delimiter: da, stream: sa, .. },
                TokenTree::Group { delimiter: db, stream: sb, .. },
            ) if da == db => {
                let (ok, sub_end) = match_seq(sa, sb, 0, bindings);
                if !ok || sub_end != sb.len() {
                    return (false, ipos);
                }
                p += 1;
                ipos += 1;
            }
            _ => return (false, ipos),
        }
    }
    (true, ipos)
}

pub fn expand_template(tmpl: &[TokenTree], bindings: &[Binding]) -> Vec<TokenTree> {
    let mut out = Vec::new();
    let mut i = 0usize;
    while i < tmpl.len() {
        if matches!(tmpl[i], TokenTree::Punct { ch: '$', .. }) && i + 1 < tmpl.len() {
            if let TokenTree::Ident { name, .. } = &tmpl[i + 1] {
                if let Some(b) = bindings.iter().find(|b| &b.name == name) {
                    out.extend(b.tokens.iter().cloned());
                    i += 2;
                    continue;
                }
            }
        }
        match &tmpl[i] {
            TokenTree::Group { delimiter, stream, closed_cleanly } => {
                out.push(TokenTree::Group {
                    delimiter: *delimiter,
                    stream: expand_template(stream, bindings),
                    closed_cleanly: *closed_cleanly,
                });
            }
            other => out.push(other.clone()),
        }
        i += 1;
    }
    out
}
