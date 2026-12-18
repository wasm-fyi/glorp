use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoveState {
    Worklist,
    Active,
    Coalesced,
    Constrained,
    Frozen,
}

#[derive(Clone, Copy, Debug)]
pub struct MoveEdge {
    pub dst: usize,
    pub src: usize,
    pub state: MoveState,
}

/// Compact symmetric bit-matrix interference graph backed by FixedBitSet
pub struct InterferenceGraph {
    pub n: usize,
    pub k: usize,
    /// Upper/full symmetric bit matrix: bit(u * n + v)
    adj_set: FixedBitSet,
    pub adj_list: Vec<Vec<usize>>,
    pub degree: Vec<usize>,
    pub move_list: Vec<SmallVec<[usize; 4]>>,
    pub moves: Vec<MoveEdge>,
}

impl InterferenceGraph {
    pub fn new(n: usize, k: usize) -> Self {
        let mut degree = vec![0usize; n];
        // Precolored nodes have "infinite" degree so they are never simplified/spilled
        for d in degree.iter_mut().take(k) {
            *d = usize::MAX / 4;
        }
        Self {
            n,
            k,
            adj_set: FixedBitSet::with_capacity(n * n),
            adj_list: vec![Vec::new(); n],
            degree,
            move_list: vec![SmallVec::new(); n],
            moves: Vec::new(),
        }
    }

    #[inline]
    pub fn has_edge(&self, u: usize, v: usize) -> bool {
        self.adj_set.contains(u * self.n + v)
    }

    #[inline]
    pub fn add_edge(&mut self, u: usize, v: usize) {
        if u == v || self.has_edge(u, v) {
            return;
        }
        self.adj_set.insert(u * self.n + v);
        self.adj_set.insert(v * self.n + u);
        if u >= self.k {
            self.adj_list[u].push(v);
            self.degree[u] += 1;
        }
        if v >= self.k {
            self.adj_list[v].push(u);
            self.degree[v] += 1;
        }
    }

    pub fn add_move(&mut self, dst: usize, src: usize) -> usize {
        let mid = self.moves.len();
        self.moves.push(MoveEdge {
            dst,
            src,
            state: MoveState::Worklist,
        });
        self.move_list[dst].push(mid);
        if src != dst {
            self.move_list[src].push(mid);
        }
        mid
    }
}
