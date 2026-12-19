extern crate alloc;

use alloc::boxed::Box;
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

use crate::ast::Pat;
use crate::types::CtorInfo;

/// An occurrence identifies a sub-value reached by projecting fields from the scrutinee.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum Step {
    CtorField { ctor: String, field_idx: usize },
    TupleField { arity: usize, field_idx: usize },
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Occurrence(pub Vec<Step>);

impl Occurrence {
    pub fn root() -> Self {
        Self(Vec::new())
    }

    pub fn push(&self, step: Step) -> Self {
        let mut v = self.0.clone();
        v.push(step);
        Self(v)
    }
}

/// Decision tree compiled via Maranget's algorithm ("Compiling Pattern Matching to Good Decision Trees").
#[derive(Debug, Clone)]
pub enum DecisionTree {
    Fail,
    Leaf {
        arm_idx: usize,
        bindings: Vec<(String, Occurrence)>,
    },
    SwitchCtor {
        occ: Occurrence,
        cases: Vec<(String, u32, usize, DecisionTree)>, // (ctor_name, tag, arity, subtree)
        default: Option<Box<DecisionTree>>,
    },
    SwitchInt {
        occ: Occurrence,
        cases: Vec<(i32, DecisionTree)>,
        default: Box<DecisionTree>,
    },
    SwitchBool {
        occ: Occurrence,
        on_true: Box<DecisionTree>,
        on_false: Box<DecisionTree>,
    },
    ExpandTuple {
        occ: Occurrence,
        arity: usize,
        next: Box<DecisionTree>,
    },
}

#[derive(Debug, Clone)]
pub struct CompileStats {
    pub tree_nodes: usize,
    pub reachable_arms: BTreeSet<usize>,
    pub has_fail: bool,
}

#[derive(Debug, Clone)]
struct Row {
    pats: Vec<Pat>,
    bindings: Vec<(String, Occurrence)>,
    arm_idx: usize,
}

pub fn compile_match(
    arms: &[Pat],
    ctors: &BTreeMap<String, CtorInfo>,
) -> (DecisionTree, CompileStats) {
    let mut rows = Vec::new();
    for (idx, p) in arms.iter().enumerate() {
        for expanded in expand_or_pat(p) {
            rows.push(Row {
                pats: vec![expanded],
                bindings: Vec::new(),
                arm_idx: idx,
            });
        }
    }
    let occs = vec![Occurrence::root()];
    let tree = compile_matrix(rows, &occs, ctors);
    let mut stats = CompileStats {
        tree_nodes: 0,
        reachable_arms: BTreeSet::new(),
        has_fail: false,
    };
    collect_stats(&tree, &mut stats);
    (tree, stats)
}

fn expand_or_pat(p: &Pat) -> Vec<Pat> {
    match p {
        Pat::Or(a, b) => {
            let mut v = expand_or_pat(a);
            v.extend(expand_or_pat(b));
            v
        }
        Pat::Tuple(ps) => {
            let mut acc = vec![Vec::new()];
            for sub in ps {
                let opts = expand_or_pat(sub);
                let mut next = Vec::new();
                for prefix in &acc {
                    for o in &opts {
                        let mut item = prefix.clone();
                        item.push(o.clone());
                        next.push(item);
                    }
                }
                acc = next;
            }
            acc.into_iter().map(Pat::Tuple).collect()
        }
        Pat::Ctor(c, ps) => {
            let mut acc = vec![Vec::new()];
            for sub in ps {
                let opts = expand_or_pat(sub);
                let mut next = Vec::new();
                for prefix in &acc {
                    for o in &opts {
                        let mut item = prefix.clone();
                        item.push(o.clone());
                        next.push(item);
                    }
                }
                acc = next;
            }
            acc.into_iter()
                .map(|args| Pat::Ctor(c.clone(), args))
                .collect()
        }
        other => vec![other.clone()],
    }
}

fn is_wildcard(p: &Pat) -> bool {
    matches!(p, Pat::Wild | Pat::Var(_))
}

fn compile_matrix(
    rows: Vec<Row>,
    occs: &[Occurrence],
    ctors: &BTreeMap<String, CtorInfo>,
) -> DecisionTree {
    if rows.is_empty() {
        return DecisionTree::Fail;
    }

    // If first row consists entirely of wildcards / variables, match succeeds immediately!
    if rows[0].pats.iter().all(is_wildcard) {
        let mut bindings = rows[0].bindings.clone();
        for (p, occ) in rows[0].pats.iter().zip(occs.iter()) {
            if let Pat::Var(name) = p {
                bindings.push((name.clone(), occ.clone()));
            }
        }
        return DecisionTree::Leaf {
            arm_idx: rows[0].arm_idx,
            bindings,
        };
    }

    // Column selection heuristic (Maranget necessity + smallest branching factor):
    // Prefer a column where row 0 is non-wildcard and that has the most non-wildcard rows.
    let ncols = occs.len();
    let mut best_col = 0usize;
    let mut best_score = -1i32;
    for c in 0..ncols {
        if is_wildcard(&rows[0].pats[c]) {
            continue;
        }
        let mut score = 0i32;
        for r in &rows {
            if !is_wildcard(&r.pats[c]) {
                score += 10;
            } else {
                break;
            }
        }
        if matches!(rows[0].pats[c], Pat::Tuple(_)) {
            score += 1000; // Always expand tuples eagerly (irrefutable)
        }
        if score > best_score {
            best_score = score;
            best_col = c;
        }
    }

    let col_occ = occs[best_col].clone();

    // Check head constructor kind in best_col
    if let Some(arity) = rows.iter().find_map(|r| match &r.pats[best_col] {
        Pat::Tuple(ps) => Some(ps.len()),
        _ => None,
    }) {
        // Irrefutable tuple expansion
        let mut new_occs = Vec::with_capacity(occs.len() - 1 + arity);
        for (i, o) in occs.iter().enumerate() {
            if i == best_col {
                for f in 0..arity {
                    new_occs.push(col_occ.push(Step::TupleField {
                        arity,
                        field_idx: f,
                    }));
                }
            } else {
                new_occs.push(o.clone());
            }
        }

        let mut new_rows = Vec::with_capacity(rows.len());
        for r in rows {
            let mut pats = Vec::with_capacity(r.pats.len() - 1 + arity);
            let mut bindings = r.bindings;
            for (i, p) in r.pats.into_iter().enumerate() {
                if i == best_col {
                    match p {
                        Pat::Tuple(sub) => pats.extend(sub),
                        Pat::Var(v) => {
                            bindings.push((v, col_occ.clone()));
                            for _ in 0..arity {
                                pats.push(Pat::Wild);
                            }
                        }
                        _ => {
                            for _ in 0..arity {
                                pats.push(Pat::Wild);
                            }
                        }
                    }
                } else {
                    pats.push(p);
                }
            }
            new_rows.push(Row {
                pats,
                bindings,
                arm_idx: r.arm_idx,
            });
        }

        let next = compile_matrix(new_rows, &new_occs, ctors);
        return DecisionTree::ExpandTuple {
            occ: col_occ,
            arity,
            next: Box::new(next),
        };
    }

    // Boolean switch
    if rows
        .iter()
        .any(|r| matches!(r.pats[best_col], Pat::Bool(_)))
    {
        let mut new_occs = occs.to_vec();
        new_occs.remove(best_col);
        let true_rows = specialize_bool(&rows, best_col, &col_occ, true);
        let false_rows = specialize_bool(&rows, best_col, &col_occ, false);
        return DecisionTree::SwitchBool {
            occ: col_occ,
            on_true: Box::new(compile_matrix(true_rows, &new_occs, ctors)),
            on_false: Box::new(compile_matrix(false_rows, &new_occs, ctors)),
        };
    }

    // Integer literal switch
    if rows
        .iter()
        .any(|r| matches!(r.pats[best_col], Pat::Int(_)))
    {
        let mut new_occs = occs.to_vec();
        new_occs.remove(best_col);
        let mut lits = BTreeSet::new();
        for r in &rows {
            if let Pat::Int(v) = r.pats[best_col] {
                lits.insert(v);
            }
        }
        let mut cases = Vec::with_capacity(lits.len());
        for lit in lits {
            let spec = specialize_int(&rows, best_col, &col_occ, lit);
            cases.push((lit, compile_matrix(spec, &new_occs, ctors)));
        }
        let def_rows = default_matrix(&rows, best_col, &col_occ);
        let default = Box::new(compile_matrix(def_rows, &new_occs, ctors));
        return DecisionTree::SwitchInt {
            occ: col_occ,
            cases,
            default,
        };
    }

    // ADT constructor switch
    let mut head_ctors: BTreeMap<String, (u32, usize)> = BTreeMap::new();
    let mut total_signature = 0usize;
    for r in &rows {
        if let Pat::Ctor(cname, args) = &r.pats[best_col] {
            if let Some(ci) = ctors.get(cname) {
                head_ctors.insert(cname.clone(), (ci.tag, args.len()));
                total_signature = ci.total_ctors;
            }
        }
    }

    let mut cases = Vec::with_capacity(head_ctors.len());
    for (cname, (tag, arity)) in &head_ctors {
        let mut new_occs = Vec::with_capacity(occs.len() - 1 + *arity);
        for (i, o) in occs.iter().enumerate() {
            if i == best_col {
                for f in 0..*arity {
                    new_occs.push(col_occ.push(Step::CtorField {
                        ctor: cname.clone(),
                        field_idx: f,
                    }));
                }
            } else {
                new_occs.push(o.clone());
            }
        }
        let spec_rows = specialize_ctor(&rows, best_col, &col_occ, cname, *arity);
        let subtree = compile_matrix(spec_rows, &new_occs, ctors);
        cases.push((cname.clone(), *tag, *arity, subtree));
    }
    cases.sort_by_key(|(_, tag, _, _)| *tag);

    let default = if total_signature > 0 && head_ctors.len() == total_signature {
        None // Complete constructor signature! No default branch needed.
    } else {
        let mut new_occs = occs.to_vec();
        new_occs.remove(best_col);
        let def_rows = default_matrix(&rows, best_col, &col_occ);
        Some(Box::new(compile_matrix(def_rows, &new_occs, ctors)))
    };

    DecisionTree::SwitchCtor {
        occ: col_occ,
        cases,
        default,
    }
}

fn specialize_bool(rows: &[Row], col: usize, col_occ: &Occurrence, val: bool) -> Vec<Row> {
    let mut out = Vec::new();
    for r in rows {
        match &r.pats[col] {
            Pat::Bool(b) if *b == val => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Wild => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Var(v) => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                let mut bindings = r.bindings.clone();
                bindings.push((v.clone(), col_occ.clone()));
                out.push(Row {
                    pats,
                    bindings,
                    arm_idx: r.arm_idx,
                });
            }
            _ => {}
        }
    }
    out
}

fn specialize_int(rows: &[Row], col: usize, col_occ: &Occurrence, val: i32) -> Vec<Row> {
    let mut out = Vec::new();
    for r in rows {
        match &r.pats[col] {
            Pat::Int(n) if *n == val => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Wild => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Var(v) => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                let mut bindings = r.bindings.clone();
                bindings.push((v.clone(), col_occ.clone()));
                out.push(Row {
                    pats,
                    bindings,
                    arm_idx: r.arm_idx,
                });
            }
            _ => {}
        }
    }
    out
}

fn specialize_ctor(
    rows: &[Row],
    col: usize,
    col_occ: &Occurrence,
    cname: &str,
    arity: usize,
) -> Vec<Row> {
    let mut out = Vec::new();
    for r in rows {
        match &r.pats[col] {
            Pat::Ctor(c, sub) if c == cname => {
                let mut pats = Vec::with_capacity(r.pats.len() - 1 + arity);
                for (i, p) in r.pats.iter().enumerate() {
                    if i == col {
                        pats.extend(sub.iter().cloned());
                    } else {
                        pats.push(p.clone());
                    }
                }
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Wild => {
                let mut pats = Vec::with_capacity(r.pats.len() - 1 + arity);
                for (i, p) in r.pats.iter().enumerate() {
                    if i == col {
                        for _ in 0..arity {
                            pats.push(Pat::Wild);
                        }
                    } else {
                        pats.push(p.clone());
                    }
                }
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Var(v) => {
                let mut pats = Vec::with_capacity(r.pats.len() - 1 + arity);
                for (i, p) in r.pats.iter().enumerate() {
                    if i == col {
                        for _ in 0..arity {
                            pats.push(Pat::Wild);
                        }
                    } else {
                        pats.push(p.clone());
                    }
                }
                let mut bindings = r.bindings.clone();
                bindings.push((v.clone(), col_occ.clone()));
                out.push(Row {
                    pats,
                    bindings,
                    arm_idx: r.arm_idx,
                });
            }
            _ => {}
        }
    }
    out
}

fn default_matrix(rows: &[Row], col: usize, col_occ: &Occurrence) -> Vec<Row> {
    let mut out = Vec::new();
    for r in rows {
        match &r.pats[col] {
            Pat::Wild => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                out.push(Row {
                    pats,
                    bindings: r.bindings.clone(),
                    arm_idx: r.arm_idx,
                });
            }
            Pat::Var(v) => {
                let mut pats = r.pats.clone();
                pats.remove(col);
                let mut bindings = r.bindings.clone();
                bindings.push((v.clone(), col_occ.clone()));
                out.push(Row {
                    pats,
                    bindings,
                    arm_idx: r.arm_idx,
                });
            }
            _ => {}
        }
    }
    out
}

fn collect_stats(dt: &DecisionTree, stats: &mut CompileStats) {
    stats.tree_nodes += 1;
    match dt {
        DecisionTree::Fail => stats.has_fail = true,
        DecisionTree::Leaf { arm_idx, .. } => {
            stats.reachable_arms.insert(*arm_idx);
        }
        DecisionTree::SwitchCtor { cases, default, .. } => {
            for (_, _, _, sub) in cases {
                collect_stats(sub, stats);
            }
            if let Some(d) = default {
                collect_stats(d, stats);
            }
        }
        DecisionTree::SwitchInt { cases, default, .. } => {
            for (_, sub) in cases {
                collect_stats(sub, stats);
            }
            collect_stats(default, stats);
        }
        DecisionTree::SwitchBool {
            on_true, on_false, ..
        } => {
            collect_stats(on_true, stats);
            collect_stats(on_false, stats);
        }
        DecisionTree::ExpandTuple { next, .. } => collect_stats(next, stats),
    }
}
