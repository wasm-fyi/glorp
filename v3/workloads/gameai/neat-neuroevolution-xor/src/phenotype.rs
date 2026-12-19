use core::arch::wasm32::{f32x4, f32x4_extract_lane, f32x4_gt, f32x4_lt, f32x4_relaxed_madd, f32x4_splat, u32x4_relaxed_laneselect};
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

use crate::genome::{Genome, NodeKind};

#[link(wasm_import_module = "env")]
extern "C" {
    fn neat_accum_node_batch4(
        edges_ptr: *const EdgeEntry,
        acts_ptr: *const [f32; 4],
        start: u32,
        len: u32,
        bias: f32,
        out4_ptr: *mut [f32; 4],
    );
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct EdgeEntry {
    pub src_slot: u32,
    pub weight: f32,
}

#[derive(Clone, Copy)]
pub struct EvalNode {
    pub slot: u32,
    pub edge_start: u32,
    pub edge_len: u32,
    pub bias: f32,
}

pub struct CompiledNet {
    pub num_slots: usize,
    pub bias_slot: u32,
    pub sensor_slots: SmallVec<[u32; 8]>,
    pub output_slots: SmallVec<[u32; 4]>,
    pub eval_order: Vec<EvalNode>,
    pub edges: Vec<EdgeEntry>,
}

impl CompiledNet {
    pub fn from_genome(g: &Genome) -> Self {
        let num_slots = g.nodes.len();
        let mut id_to_slot: FxHashMap<u32, usize> = FxHashMap::default();
        for (slot, n) in g.nodes.iter().enumerate() {
            id_to_slot.insert(n.id, slot);
        }

        let mut bias_slot = 0u32;
        let mut sensor_slots: SmallVec<[u32; 8]> = SmallVec::new();
        let mut output_slots: SmallVec<[u32; 4]> = SmallVec::new();
        for (slot, n) in g.nodes.iter().enumerate() {
            match n.kind {
                NodeKind::Bias => bias_slot = slot as u32,
                NodeKind::Sensor => sensor_slots.push(slot as u32),
                NodeKind::Output => output_slots.push(slot as u32),
                NodeKind::Hidden => {}
            }
        }

        // Build incoming adjacency and outgoing adjacency over dense slots
        let mut incoming: Vec<SmallVec<[EdgeEntry; 8]>> = vec![SmallVec::new(); num_slots];
        let mut outgoing: Vec<SmallVec<[usize; 8]>> = vec![SmallVec::new(); num_slots];
        let mut indegree: Vec<u32> = vec![0; num_slots];

        for c in &g.conns {
            if !c.enabled {
                continue;
            }
            let Some(&u) = id_to_slot.get(&c.in_node) else { continue };
            let Some(&v) = id_to_slot.get(&c.out_node) else { continue };
            incoming[v].push(EdgeEntry {
                src_slot: u as u32,
                weight: c.weight,
            });
            outgoing[u].push(v);
            indegree[v] += 1;
        }

        // Kahn's topological sort
        let mut queue: SmallVec<[usize; 32]> = SmallVec::new();
        for (slot, &deg) in indegree.iter().enumerate() {
            if deg == 0 {
                queue.push(slot);
            }
        }

        let mut topo: Vec<usize> = Vec::with_capacity(num_slots);
        let mut head = 0usize;
        while head < queue.len() {
            let u = queue[head];
            head += 1;
            topo.push(u);
            for &v in &outgoing[u] {
                indegree[v] -= 1;
                if indegree[v] == 0 {
                    queue.push(v);
                }
            }
        }

        let mut eval_order = Vec::with_capacity(num_slots);
        let mut edges = Vec::with_capacity(g.conns.len());
        for slot in topo {
            let node = g.nodes[slot];
            if node.kind == NodeKind::Sensor || node.kind == NodeKind::Bias {
                continue;
            }
            let start = edges.len() as u32;
            for &e in &incoming[slot] {
                edges.push(e);
            }
            let len = edges.len() as u32 - start;
            eval_order.push(EvalNode {
                slot: slot as u32,
                edge_start: start,
                edge_len: len,
                bias: node.bias,
            });
        }

        Self {
            num_slots,
            bias_slot,
            sensor_slots,
            output_slots,
            eval_order,
            edges,
        }
    }

    #[inline]
    fn steep_sigmoid_4(z: [f32; 4]) -> [f32; 4] {
        // Steepened NEAT logistic sigmoid: 1 / (1 + exp(-4.9 * x))
        let mut out = [0.0f32; 4];
        let v_z = f32x4(z[0], z[1], z[2], z[3]);
        let scaled = f32x4_relaxed_madd(v_z, f32x4_splat(-4.9), f32x4_splat(0.0));
        // Clamp exponent argument for numerical safety, then compute expf per lane
        let clamped_lo = f32x4_splat(-24.0);
        let clamped_hi = f32x4_splat(24.0);
        let mask_lo = f32x4_lt(scaled, clamped_lo);
        let s1 = u32x4_relaxed_laneselect(clamped_lo, scaled, mask_lo);
        let mask_hi = f32x4_gt(s1, clamped_hi);
        let s2 = u32x4_relaxed_laneselect(clamped_hi, s1, mask_hi);

        let a0 = f32x4_extract_lane::<0>(s2);
        let a1 = f32x4_extract_lane::<1>(s2);
        let a2 = f32x4_extract_lane::<2>(s2);
        let a3 = f32x4_extract_lane::<3>(s2);

        out[0] = 1.0 / (1.0 + libm::expf(a0));
        out[1] = 1.0 / (1.0 + libm::expf(a1));
        out[2] = 1.0 / (1.0 + libm::expf(a2));
        out[3] = 1.0 / (1.0 + libm::expf(a3));
        out
    }

    /// Evaluates 4 input patterns simultaneously across the network.
    pub fn eval_batch4(&self, inputs: &[[f32; 4]], acts_buf: &mut Vec<[f32; 4]>, out: &mut [f32; 4]) {
        acts_buf.clear();
        acts_buf.resize(self.num_slots, [0.0; 4]);
        acts_buf[self.bias_slot as usize] = [1.0, 1.0, 1.0, 1.0];

        for (idx, &slot) in self.sensor_slots.iter().enumerate() {
            if idx < inputs.len() {
                acts_buf[slot as usize] = inputs[idx];
            }
        }

        for node in &self.eval_order {
            let mut sum4 = [node.bias; 4];
            if node.edge_len > 0 {
                unsafe {
                    neat_accum_node_batch4(
                        self.edges.as_ptr(),
                        acts_buf.as_ptr(),
                        node.edge_start,
                        node.edge_len,
                        node.bias,
                        &mut sum4 as *mut [f32; 4],
                    );
                }
            }
            let activated = Self::steep_sigmoid_4(sum4);
            acts_buf[node.slot as usize] = activated;
        }

        if let Some(&oslot) = self.output_slots.first() {
            *out = acts_buf[oslot as usize];
        }
    }
}
