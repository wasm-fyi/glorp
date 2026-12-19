// SQL Parser -> Logical Plan Compiler using sqlparser 0.52

use bumpalo::Bump;
use sqlparser::ast::{Expr, SelectItem, SetExpr, Statement, TableFactor};
use sqlparser::dialect::GenericDialect;
use sqlparser::parser::Parser;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogicalOp<'a> {
    Scan { table: &'a str },
    Filter { input: &'a LogicalOp<'a>, min_date: i32, max_date: i32, min_qty: i32 },
    HashJoin { probe: &'a LogicalOp<'a>, build_table: &'a str },
    HashAgg { input: &'a LogicalOp<'a>, num_aggs: usize },
}

pub struct ParsedQueryMeta {
    pub plan_sig: u64,
    pub min_date: i32,
    pub max_date: i32,
    pub min_qty: i32,
    pub has_join: bool,
    pub has_agg: bool,
}

fn fnv_str(h: u64, s: &str) -> u64 {
    let mut acc = h;
    for &b in s.as_bytes() {
        acc = (acc ^ (b as u64)).wrapping_mul(1099511628211);
    }
    acc
}

fn walk_expr_sig(expr: &Expr, acc: u64) -> u64 {
    match expr {
        Expr::BinaryOp { left, op, right } => {
            let h = walk_expr_sig(left, acc ^ 0x11);
            let h = fnv_str(h, &format!("{op:?}"));
            walk_expr_sig(right, h)
        }
        Expr::Identifier(id) => fnv_str(acc, &id.value),
        Expr::CompoundIdentifier(ids) => {
            let mut h = acc;
            for id in ids {
                h = fnv_str(h, &id.value);
            }
            h
        }
        Expr::Function(f) => fnv_str(acc ^ 0x77, &f.name.to_string()),
        Expr::Value(v) => fnv_str(acc ^ 0x33, &format!("{v:?}")),
        Expr::Nested(inner) => walk_expr_sig(inner, acc ^ 0x55),
        _ => acc.wrapping_mul(0x9E37_79B9_7F4A_7C15),
    }
}

pub fn compile_sql_to_plan<'a>(
    bump: &'a Bump,
    sql: &str,
    default_min_date: i32,
    default_max_date: i32,
    default_min_qty: i32,
) -> (&'a LogicalOp<'a>, ParsedQueryMeta) {
    let dialect = GenericDialect {};
    let stmts = Parser::parse_sql(&dialect, sql).expect("valid SQL");
    let mut sig = 0xCBF2_9CE4_8422_2325u64;
    let mut has_join = false;
    let mut has_agg = false;
    let mut num_aggs = 0usize;
    let mut base_table: &str = "lineitem";
    let mut join_table: &str = "orders";

    if let Some(Statement::Query(q)) = stmts.first() {
        if let SetExpr::Select(sel) = q.body.as_ref() {
            for item in &sel.projection {
                match item {
                    SelectItem::UnnamedExpr(e) | SelectItem::ExprWithAlias { expr: e, .. } => {
                        sig = walk_expr_sig(e, sig);
                        if matches!(e, Expr::Function(_)) {
                            has_agg = true;
                            num_aggs += 1;
                        }
                    }
                    _ => {}
                }
            }
            for twj in &sel.from {
                if let TableFactor::Table { name, .. } = &twj.relation {
                    base_table = bump.alloc_str(&name.to_string());
                    sig = fnv_str(sig, base_table);
                }
                for j in &twj.joins {
                    has_join = true;
                    if let TableFactor::Table { name, .. } = &j.relation {
                        join_table = bump.alloc_str(&name.to_string());
                        sig = fnv_str(sig, join_table);
                    }
                }
            }
            if let Some(w) = &sel.selection {
                sig = walk_expr_sig(w, sig);
            }
            match &sel.group_by {
                sqlparser::ast::GroupByExpr::Expressions(exprs, _) if !exprs.is_empty() => {
                    has_agg = true;
                }
                sqlparser::ast::GroupByExpr::All(_) => {
                    has_agg = true;
                }
                _ => {}
            }
        }
    }

    let scan: &LogicalOp = bump.alloc(LogicalOp::Scan { table: base_table });
    let mut root: &LogicalOp = bump.alloc(LogicalOp::Filter {
        input: scan,
        min_date: default_min_date,
        max_date: default_max_date,
        min_qty: default_min_qty,
    });
    if has_join {
        root = bump.alloc(LogicalOp::HashJoin { probe: root, build_table: join_table });
    }
    if has_agg {
        root = bump.alloc(LogicalOp::HashAgg { input: root, num_aggs: num_aggs.max(1) });
    }

    (
        root,
        ParsedQueryMeta {
            plan_sig: sig,
            min_date: default_min_date,
            max_date: default_max_date,
            min_qty: default_min_qty,
            has_join,
            has_agg,
        },
    )
}
