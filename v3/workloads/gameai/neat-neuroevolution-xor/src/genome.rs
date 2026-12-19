use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

use crate::innovation::InnovationTable;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum NodeKind {
    Sensor,
    Bias,
    Hidden,
    Output,
}

#[derive(Clone, Copy, Debug)]
pub struct NodeGene {
    pub id: u32,
    pub kind: NodeKind,
    pub bias: f32,
}

#[derive(Clone, Copy, Debug)]
pub struct ConnGene {
    pub in_node: u32,
    pub out_node: u32,
    pub weight: f32,
    pub enabled: bool,
    pub innovation: u32,
}

#[derive(Clone)]
pub struct Genome {
    pub nodes: Vec<NodeGene>,
    pub conns: Vec<ConnGene>,
    pub fitness: f32,
    pub adjusted_fitness: f32,
    pub species_id: u32,
}

#[inline]
pub fn rng_f32(rng: &mut ChaCha8Rng) -> f32 {
    let bits = rng.next_u32() >> 8;
    (bits as f32) * (1.0 / 16777216.0)
}

#[inline]
pub fn rng_signed(rng: &mut ChaCha8Rng) -> f32 {
    rng_f32(rng) * 2.0 - 1.0
}

#[inline]
pub fn rng_range(rng: &mut ChaCha8Rng, hi: usize) -> usize {
    if hi <= 1 {
        return 0;
    }
    (rng.next_u32() as usize) % hi
}

impl Genome {
    pub fn minimal_mlp(
        num_inputs: usize,
        num_outputs: usize,
        rng: &mut ChaCha8Rng,
        innov: &mut InnovationTable,
    ) -> Self {
        let mut nodes = Vec::with_capacity(1 + num_inputs + num_outputs);
        // Node 0 = bias, 1..=num_inputs = sensors, next = outputs
        nodes.push(NodeGene {
            id: 0,
            kind: NodeKind::Bias,
            bias: 0.0,
        });
        for i in 0..num_inputs {
            nodes.push(NodeGene {
                id: (i + 1) as u32,
                kind: NodeKind::Sensor,
                bias: 0.0,
            });
        }
        let out_start = 1 + num_inputs;
        for o in 0..num_outputs {
            nodes.push(NodeGene {
                id: (out_start + o) as u32,
                kind: NodeKind::Output,
                bias: rng_signed(rng) * 0.5,
            });
        }

        let mut conns = Vec::with_capacity((num_inputs + 1) * num_outputs);
        for s in 0..=num_inputs {
            for o in 0..num_outputs {
                let in_id = s as u32;
                let out_id = (out_start + o) as u32;
                let id = innov.get_or_create_conn(in_id, out_id);
                conns.push(ConnGene {
                    in_node: in_id,
                    out_node: out_id,
                    weight: rng_signed(rng) * 1.5,
                    enabled: true,
                    innovation: id,
                });
            }
        }

        Self {
            nodes,
            conns,
            fitness: 0.0,
            adjusted_fitness: 0.0,
            species_id: 0,
        }
    }

    pub fn has_node(&self, id: u32) -> bool {
        self.nodes.iter().any(|n| n.id == id)
    }

    pub fn has_conn(&self, in_node: u32, out_node: u32) -> bool {
        self.conns
            .iter()
            .any(|c| c.in_node == in_node && c.out_node == out_node)
    }

    /// Returns true if adding `in_node -> out_node` would create a directed cycle.
    pub fn creates_cycle(&self, in_node: u32, out_node: u32) -> bool {
        if in_node == out_node {
            return true;
        }
        // Check if `in_node` is reachable from `out_node` via existing connections.
        let mut stack: SmallVec<[u32; 32]> = SmallVec::new();
        let mut visited: SmallVec<[u32; 32]> = SmallVec::new();
        stack.push(out_node);
        visited.push(out_node);

        while let Some(cur) = stack.pop() {
            if cur == in_node {
                return true;
            }
            for c in &self.conns {
                if c.in_node == cur && !visited.contains(&c.out_node) {
                    visited.push(c.out_node);
                    stack.push(c.out_node);
                }
            }
        }
        false
    }

    pub fn mutate_weights(&mut self, rng: &mut ChaCha8Rng) {
        for c in &mut self.conns {
            let p = rng_f32(rng);
            if p < 0.80 {
                if rng_f32(rng) < 0.90 {
                    c.weight = (c.weight + rng_signed(rng) * 0.45).clamp(-8.0, 8.0);
                } else {
                    c.weight = rng_signed(rng) * 2.5;
                }
            }
        }
        for n in &mut self.nodes {
            if n.kind == NodeKind::Hidden || n.kind == NodeKind::Output {
                let p = rng_f32(rng);
                if p < 0.35 {
                    if rng_f32(rng) < 0.88 {
                        n.bias = (n.bias + rng_signed(rng) * 0.35).clamp(-6.0, 6.0);
                    } else {
                        n.bias = rng_signed(rng) * 2.0;
                    }
                }
            }
        }
    }

    pub fn mutate_add_connection(&mut self, rng: &mut ChaCha8Rng, innov: &mut InnovationTable) {
        let n = self.nodes.len();
        if n < 2 {
            return;
        }
        for _ in 0..24 {
            let a = self.nodes[rng_range(rng, n)];
            let b = self.nodes[rng_range(rng, n)];
            if b.kind == NodeKind::Sensor || b.kind == NodeKind::Bias {
                continue;
            }
            if a.id == b.id || self.has_conn(a.id, b.id) || self.creates_cycle(a.id, b.id) {
                continue;
            }
            let id = innov.get_or_create_conn(a.id, b.id);
            self.conns.push(ConnGene {
                in_node: a.id,
                out_node: b.id,
                weight: rng_signed(rng) * 1.5,
                enabled: true,
                innovation: id,
            });
            self.conns.sort_unstable_by_key(|c| c.innovation);
            return;
        }
    }

    pub fn mutate_add_node(&mut self, rng: &mut ChaCha8Rng, innov: &mut InnovationTable) {
        if self.nodes.len() >= 40 {
            return;
        }
        let mut enabled_indices: SmallVec<[usize; 64]> = SmallVec::new();
        for (i, c) in self.conns.iter().enumerate() {
            if c.enabled {
                enabled_indices.push(i);
            }
        }
        if enabled_indices.is_empty() {
            return;
        }
        let chosen_idx = enabled_indices[rng_range(rng, enabled_indices.len())];
        let old_in = self.conns[chosen_idx].in_node;
        let old_out = self.conns[chosen_idx].out_node;
        let old_w = self.conns[chosen_idx].weight;
        let old_innov = self.conns[chosen_idx].innovation;

        let (new_node_id, innov1, innov2) = innov.get_or_create_split(old_innov);
        if self.has_node(new_node_id) {
            return;
        }
        self.conns[chosen_idx].enabled = false;
        self.nodes.push(NodeGene {
            id: new_node_id,
            kind: NodeKind::Hidden,
            bias: 0.0,
        });
        self.conns.push(ConnGene {
            in_node: old_in,
            out_node: new_node_id,
            weight: 1.0,
            enabled: true,
            innovation: innov1,
        });
        self.conns.push(ConnGene {
            in_node: new_node_id,
            out_node: old_out,
            weight: old_w,
            enabled: true,
            innovation: innov2,
        });
        self.conns.sort_unstable_by_key(|c| c.innovation);
    }

    pub fn mutate_toggle_enable(&mut self, rng: &mut ChaCha8Rng) {
        if self.conns.is_empty() {
            return;
        }
        let idx = rng_range(rng, self.conns.len());
        self.conns[idx].enabled = !self.conns[idx].enabled;
    }

    /// Stanley & Miikkulainen historical-marking crossover.
    /// `fit` is assumed to have >= fitness than `other`.
    pub fn crossover(fit: &Genome, other: &Genome, rng: &mut ChaCha8Rng) -> Genome {
        let equal_fit = (fit.fitness - other.fitness).abs() < 1e-6;
        let mut child_conns = Vec::with_capacity(fit.conns.len().max(other.conns.len()));

        let mut i = 0usize;
        let mut j = 0usize;
        while i < fit.conns.len() && j < other.conns.len() {
            let ca = fit.conns[i];
            let cb = other.conns[j];
            if ca.innovation == cb.innovation {
                let mut gene = if rng_f32(rng) < 0.5 { ca } else { cb };
                if (!ca.enabled || !cb.enabled) && rng_f32(rng) < 0.75 {
                    gene.enabled = false;
                }
                child_conns.push(gene);
                i += 1;
                j += 1;
            } else if ca.innovation < cb.innovation {
                child_conns.push(ca);
                i += 1;
            } else {
                if equal_fit && rng_f32(rng) < 0.5 {
                    child_conns.push(cb);
                }
                j += 1;
            }
        }
        while i < fit.conns.len() {
            child_conns.push(fit.conns[i]);
            i += 1;
        }

        // Collect all nodes required from fit + any included nodes from other
        let mut node_map: FxHashMap<u32, NodeGene> = FxHashMap::default();
        for &n in &fit.nodes {
            node_map.insert(n.id, n);
        }
        for &n in &other.nodes {
            if let Some(existing) = node_map.get_mut(&n.id) {
                if rng_f32(rng) < 0.5 {
                    existing.bias = n.bias;
                }
            } else if child_conns.iter().any(|c| c.in_node == n.id || c.out_node == n.id) {
                node_map.insert(n.id, n);
            }
        }

        // Filter out connections referencing nodes that failed to carry over (defensive)
        child_conns.retain(|c| node_map.contains_key(&c.in_node) && node_map.contains_key(&c.out_node));

        let mut nodes: Vec<NodeGene> = node_map.into_values().collect();
        nodes.sort_unstable_by_key(|n| n.id);

        let mut child = Genome {
            nodes,
            conns: child_conns,
            fitness: 0.0,
            adjusted_fitness: 0.0,
            species_id: fit.species_id,
        };
        // Safety pass: drop any connection that could create a cycle from mixed-parent disjoints
        let mut safe_conns = Vec::with_capacity(child.conns.len());
        let orig_conns = core::mem::take(&mut child.conns);
        for c in orig_conns {
            if !child.creates_cycle(c.in_node, c.out_node) {
                safe_conns.push(c);
                child.conns.push(c);
            }
        }
        child.conns = safe_conns;
        child
    }

    pub fn compatibility_distance(a: &Genome, b: &Genome, c1: f32, c2: f32, c3: f32) -> f32 {
        let mut i = 0usize;
        let mut j = 0usize;
        let mut matching = 0u32;
        let mut disjoint = 0u32;
        let mut excess = 0u32;
        let mut weight_diff_sum = 0.0f32;

        while i < a.conns.len() && j < b.conns.len() {
            let ia = a.conns[i].innovation;
            let ib = b.conns[j].innovation;
            if ia == ib {
                matching += 1;
                weight_diff_sum += (a.conns[i].weight - b.conns[j].weight).abs();
                i += 1;
                j += 1;
            } else if ia < ib {
                disjoint += 1;
                i += 1;
            } else {
                disjoint += 1;
                j += 1;
            }
        }
        excess += (a.conns.len() - i) as u32 + (b.conns.len() - j) as u32;

        let max_len = a.conns.len().max(b.conns.len());
        let n_norm = if max_len < 20 { 1.0 } else { max_len as f32 };
        let avg_w = if matching > 0 {
            weight_diff_sum / (matching as f32)
        } else {
            0.0
        };
        (c1 * (excess as f32)) / n_norm + (c2 * (disjoint as f32)) / n_norm + c3 * avg_w
    }
}
