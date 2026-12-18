use alloc::vec;
use alloc::vec::Vec;
use petgraph::graph::{DiGraph, NodeIndex};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FuncUnit {
    Alu = 0,
    Mul = 1,
    Mem = 2,
    Branch = 3,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum OpKind {
    Add,
    Sub,
    Logic,
    Shift,
    Mul,
    Div,
    Load,
    Store,
    Fma,
    Branch,
}

impl OpKind {
    pub fn unit(self) -> FuncUnit {
        match self {
            OpKind::Add | OpKind::Sub | OpKind::Logic | OpKind::Shift => FuncUnit::Alu,
            OpKind::Mul | OpKind::Div | OpKind::Fma => FuncUnit::Mul,
            OpKind::Load | OpKind::Store => FuncUnit::Mem,
            OpKind::Branch => FuncUnit::Branch,
        }
    }

    pub fn latency(self) -> u32 {
        match self {
            OpKind::Add | OpKind::Sub | OpKind::Logic | OpKind::Shift => 1,
            OpKind::Mul | OpKind::Fma => 3,
            OpKind::Div => 6,
            OpKind::Load => 4,
            OpKind::Store => 1,
            OpKind::Branch => 1,
        }
    }
}

#[derive(Clone, Copy)]
pub struct InstNode {
    pub orig_idx: u16,
    pub op: OpKind,
    pub unit: FuncUnit,
    pub latency: u32,
    pub dst: Option<u8>,
    pub src1: Option<u8>,
    pub src2: Option<u8>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum DepKind {
    Raw,
    War,
    Waw,
    Mem,
}

#[derive(Clone, Copy)]
pub struct DepEdge {
    pub kind: DepKind,
    pub latency: u32,
}

pub type DepDag = DiGraph<InstNode, DepEdge>;

pub const NUM_REGS: usize = 24;

pub fn build_dep_dag(insns: &[InstNode]) -> DepDag {
    let mut dag = DiGraph::with_capacity(insns.len(), insns.len() * 2);
    let mut nodes = Vec::with_capacity(insns.len());
    for &inst in insns {
        nodes.push(dag.add_node(inst));
    }

    let mut last_writer: [Option<NodeIndex>; NUM_REGS] = [None; NUM_REGS];
    let mut readers: [Vec<NodeIndex>; NUM_REGS] = core::array::from_fn(|_| Vec::new());
    let mut last_store: Option<NodeIndex> = None;
    let mut loads_since_store: Vec<NodeIndex> = Vec::new();

    for (i, inst) in insns.iter().enumerate() {
        let cur = nodes[i];

        // Read hazards (RAW)
        for src_opt in [inst.src1, inst.src2] {
            if let Some(r) = src_opt {
                let r_idx = (r as usize) % NUM_REGS;
                if let Some(w_node) = last_writer[r_idx] {
                    if w_node != cur {
                        let lat = dag[w_node].latency;
                        dag.update_edge(w_node, cur, DepEdge { kind: DepKind::Raw, latency: lat });
                    }
                }
                readers[r_idx].push(cur);
            }
        }

        // Memory ordering dependencies (Store->Load, Load->Store, Store->Store)
        match inst.op {
            OpKind::Load => {
                if let Some(st) = last_store {
                    dag.update_edge(st, cur, DepEdge { kind: DepKind::Mem, latency: 1 });
                }
                loads_since_store.push(cur);
            }
            OpKind::Store => {
                if let Some(st) = last_store {
                    dag.update_edge(st, cur, DepEdge { kind: DepKind::Mem, latency: 1 });
                }
                for &ld in &loads_since_store {
                    dag.update_edge(ld, cur, DepEdge { kind: DepKind::Mem, latency: 1 });
                }
                loads_since_store.clear();
                last_store = Some(cur);
            }
            OpKind::Branch => {
                // Keep branch at end by depending on recent writers/stores
                if let Some(st) = last_store {
                    dag.update_edge(st, cur, DepEdge { kind: DepKind::Mem, latency: 1 });
                }
            }
            _ => {}
        }

        // Write hazards (WAW & WAR)
        if let Some(d) = inst.dst {
            let d_idx = (d as usize) % NUM_REGS;
            if let Some(prev_w) = last_writer[d_idx] {
                if prev_w != cur && dag.find_edge(prev_w, cur).is_none() {
                    dag.update_edge(prev_w, cur, DepEdge { kind: DepKind::Waw, latency: 1 });
                }
            }
            for &rd_node in &readers[d_idx] {
                if rd_node != cur && dag.find_edge(rd_node, cur).is_none() {
                    dag.update_edge(rd_node, cur, DepEdge { kind: DepKind::War, latency: 0 });
                }
            }
            readers[d_idx].clear();
            last_writer[d_idx] = Some(cur);
        }
    }

    dag
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

pub fn generate_basic_block(len: usize, seed: u64) -> Vec<InstNode> {
    let mut rng = seed ^ 0x2026_1218_cafe_babe;
    let mut out = Vec::with_capacity(len);
    let ops = [
        OpKind::Load,
        OpKind::Add,
        OpKind::Mul,
        OpKind::Shift,
        OpKind::Logic,
        OpKind::Fma,
        OpKind::Sub,
        OpKind::Store,
        OpKind::Div,
    ];

    for i in 0..len {
        let r = splitmix64(&mut rng);
        let op = if i + 1 == len {
            OpKind::Branch
        } else {
            ops[(r as usize) % ops.len()]
        };
        let dst = match op {
            OpKind::Store | OpKind::Branch => None,
            _ => Some(((r >> 8) % NUM_REGS as u64) as u8),
        };
        let src1 = Some(((r >> 16) % NUM_REGS as u64) as u8);
        let src2 = match op {
            OpKind::Load | OpKind::Shift => None,
            _ => Some(((r >> 24) % NUM_REGS as u64) as u8),
        };
        out.push(InstNode {
            orig_idx: i as u16,
            op,
            unit: op.unit(),
            latency: op.latency(),
            dst,
            src1,
            src2,
        });
    }
    let _ = vec![0u8; 0];
    out
}
