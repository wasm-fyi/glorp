//! Minimum-cost AST extractor over saturated E-Graphs via bottom-up fixed-point DP.

use crate::egraph::EGraph;
use crate::lang::{Children, ENode, Op, RecExpr};
use crate::union_find::Id;
use rustc_hash::FxHashMap;

pub trait CostFunction {
    fn op_cost(&self, node: &ENode) -> u64;
}

/// Pure AST node-count cost model.
pub struct AstSize;

impl CostFunction for AstSize {
    fn op_cost(&self, _node: &ENode) -> u64 {
        1
    }
}

/// Hardware cycle-latency cost model (heavily penalizing Div/Rem/Mul and rewarding
/// bit-twiddling shifts/masks/rotates and constants).
pub struct CycleCost;

impl CostFunction for CycleCost {
    fn op_cost(&self, node: &ENode) -> u64 {
        match node.op {
            Op::Const => 1,
            Op::Var => 1,
            Op::Neg | Op::Not | Op::And | Op::Or | Op::Xor | Op::Add | Op::Sub => 2,
            Op::Shl | Op::ShrU | Op::Rotl | Op::Eq => 2,
            Op::Abs | Op::MinU | Op::MaxU | Op::Select => 3,
            Op::Mul => 8,
            Op::DivU | Op::RemU => 24,
        }
    }
}

pub struct Extractor<'a, C: CostFunction + ?Sized> {
    egraph: &'a EGraph,
    cost_fn: &'a C,
    costs: FxHashMap<Id, (u64, ENode)>,
}

impl<'a, C: CostFunction + ?Sized> Extractor<'a, C> {
    pub fn new(egraph: &'a EGraph, cost_fn: &'a C) -> Self {
        let mut ext = Self {
            egraph,
            cost_fn,
            costs: FxHashMap::default(),
        };
        ext.find_costs();
        ext
    }

    fn node_total_cost(&self, node: &ENode) -> Option<u64> {
        let mut total = self.cost_fn.op_cost(node);
        for &c in &node.children {
            let canon = self.egraph.find(c);
            let (child_cost, _) = self.costs.get(&canon)?;
            total = total.saturating_add(*child_cost);
        }
        Some(total)
    }

    fn find_costs(&mut self) {
        let class_ids = self.egraph.sorted_class_ids();
        let mut changed = true;
        while changed {
            changed = false;
            for &cid in &class_ids {
                let cls = &self.egraph.classes[&cid];
                let mut best: Option<(u64, &ENode)> = None;
                for node in &cls.nodes {
                    if let Some(c) = self.node_total_cost(node) {
                        match best {
                            None => best = Some((c, node)),
                            Some((bc, bn)) => {
                                if c < bc || (c == bc && node < bn) {
                                    best = Some((c, node));
                                }
                            }
                        }
                    }
                }
                if let Some((best_cost, best_node)) = best {
                    let update = match self.costs.get(&cid) {
                        None => true,
                        Some((old_cost, old_node)) => {
                            best_cost < *old_cost
                                || (best_cost == *old_cost && best_node < old_node)
                        }
                    };
                    if update {
                        self.costs.insert(cid, (best_cost, best_node.clone()));
                        changed = true;
                    }
                }
            }
        }
    }

    pub fn find_best(&self, root: Id) -> (u64, RecExpr) {
        let canon = self.egraph.find(root);
        let (cost, _) = &self.costs[&canon];
        let mut expr = RecExpr::default();
        let mut memo: FxHashMap<Id, Id> = FxHashMap::default();
        self.build_dag(canon, &mut expr, &mut memo);
        (*cost, expr)
    }

    /// Builds a hash-shared (DAG-deduplicated) `RecExpr` from the DP optimal choices.
    fn build_dag(&self, cid: Id, out: &mut RecExpr, memo: &mut FxHashMap<Id, Id>) -> Id {
        let canon = self.egraph.find(cid);
        if let Some(&existing) = memo.get(&canon) {
            return existing;
        }
        let (_, ref best_node) = self.costs[&canon];
        let mut new_children: Children = Children::new();
        for &c in &best_node.children {
            let child_id = self.build_dag(c, out, memo);
            new_children.push(child_id);
        }
        let idx = out.add(ENode::with_children(
            best_node.op,
            best_node.payload,
            new_children,
        ));
        memo.insert(canon, idx);
        idx
    }
}
