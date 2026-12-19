use std::collections::{BTreeMap, VecDeque};

use petgraph::algo::tarjan_scc;
use petgraph::graph::{DiGraph, NodeIndex};
use xxhash_rust::xxh3::xxh3_64;

use crate::replica::InstanceRecord;
use crate::types::{Command, InstanceId, Status};

pub struct Executor {
    pub kv: Vec<u64>,
    pub executed_count: u64,
    pub total_sccs: u64,
    pub nontrivial_sccs: u64,
    pub max_scc_size: u32,
    pub read_checksum: u64,
}

impl Executor {
    pub fn new(num_keys: usize) -> Self {
        Self {
            kv: vec![0u64; num_keys],
            executed_count: 0,
            total_sccs: 0,
            nontrivial_sccs: 0,
            max_scc_size: 0,
            read_checksum: 0x5245_4144_0000_0001u64,
        }
    }

    /// Execute all ready committed instances using EPaxos's Tarjan-SCC algorithm.
    /// Returns any blocking (uncommitted) dependencies discovered so the caller can trigger recovery.
    pub fn execute_ready(
        &mut self,
        instances: &mut BTreeMap<InstanceId, InstanceRecord>,
    ) -> Vec<InstanceId> {
        let mut blockers = Vec::new();
        loop {
            let candidate = instances
                .iter()
                .find(|(_, rec)| rec.status == Status::Committed)
                .map(|(&id, _)| id);
            let Some(root_id) = candidate else {
                break;
            };

            // Build transitive dependency subgraph rooted at `root_id`
            let mut graph: DiGraph<InstanceId, ()> = DiGraph::new();
            let mut node_map: BTreeMap<InstanceId, NodeIndex> = BTreeMap::new();
            let mut queue: VecDeque<InstanceId> = VecDeque::new();
            let mut blocked = false;

            let root_idx = graph.add_node(root_id);
            node_map.insert(root_id, root_idx);
            queue.push_back(root_id);

            while let Some(cur_id) = queue.pop_front() {
                let cur_idx = node_map[&cur_id];
                let deps_clone = match instances.get(&cur_id) {
                    Some(rec) if rec.status == Status::Committed => rec.deps.clone(),
                    Some(rec) if rec.status == Status::Executed => continue,
                    _ => {
                        blocked = true;
                        blockers.push(cur_id);
                        break;
                    }
                };

                for dep_id in deps_clone {
                    match instances.get(&dep_id) {
                        Some(drec) if drec.status == Status::Executed => continue,
                        Some(drec) if drec.status == Status::Committed => {
                            let dep_idx = *node_map
                                .entry(dep_id)
                                .or_insert_with(|| {
                                    let idx = graph.add_node(dep_id);
                                    queue.push_back(dep_id);
                                    idx
                                });
                            // Directed edge: cur_id -> dep_id ("cur depends on dep")
                            graph.add_edge(cur_idx, dep_idx, ());
                        }
                        _ => {
                            blocked = true;
                            blockers.push(dep_id);
                        }
                    }
                }
                if blocked {
                    break;
                }
            }

            if blocked {
                // Try other committed roots that might not be blocked
                let other_ready: Vec<InstanceId> = instances
                    .iter()
                    .filter(|(&id, rec)| rec.status == Status::Committed && id != root_id)
                    .map(|(&id, _)| id)
                    .collect();
                let mut progressed = false;
                for alt_root in other_ready {
                    if self.try_execute_single_root(alt_root, instances, &mut blockers) {
                        progressed = true;
                        break;
                    }
                }
                if !progressed {
                    break;
                }
                continue;
            }

            self.apply_tarjan_sccs(&graph, instances);
        }
        blockers.sort_unstable();
        blockers.dedup();
        blockers
    }

    fn try_execute_single_root(
        &mut self,
        root_id: InstanceId,
        instances: &mut BTreeMap<InstanceId, InstanceRecord>,
        blockers: &mut Vec<InstanceId>,
    ) -> bool {
        let mut graph: DiGraph<InstanceId, ()> = DiGraph::new();
        let mut node_map: BTreeMap<InstanceId, NodeIndex> = BTreeMap::new();
        let mut queue: VecDeque<InstanceId> = VecDeque::new();

        let root_idx = graph.add_node(root_id);
        node_map.insert(root_id, root_idx);
        queue.push_back(root_id);

        while let Some(cur_id) = queue.pop_front() {
            let cur_idx = node_map[&cur_id];
            let deps_clone = match instances.get(&cur_id) {
                Some(rec) if rec.status == Status::Committed => rec.deps.clone(),
                Some(rec) if rec.status == Status::Executed => continue,
                _ => {
                    blockers.push(cur_id);
                    return false;
                }
            };
            for dep_id in deps_clone {
                match instances.get(&dep_id) {
                    Some(drec) if drec.status == Status::Executed => continue,
                    Some(drec) if drec.status == Status::Committed => {
                        let dep_idx = *node_map.entry(dep_id).or_insert_with(|| {
                            let idx = graph.add_node(dep_id);
                            queue.push_back(dep_id);
                            idx
                        });
                        graph.add_edge(cur_idx, dep_idx, ());
                    }
                    _ => {
                        blockers.push(dep_id);
                        return false;
                    }
                }
            }
        }
        self.apply_tarjan_sccs(&graph, instances);
        true
    }

    fn apply_tarjan_sccs(
        &mut self,
        graph: &DiGraph<InstanceId, ()>,
        instances: &mut BTreeMap<InstanceId, InstanceRecord>,
    ) {
        // petgraph::algo::tarjan_scc returns SCCs in reverse topological order:
        // if u -> v (u depends on v), v's SCC is returned BEFORE u's SCC!
        let sccs = tarjan_scc(graph);
        for scc in sccs {
            let sz = scc.len() as u32;
            self.total_sccs += 1;
            if sz > 1 {
                self.nontrivial_sccs += 1;
            }
            if sz > self.max_scc_size {
                self.max_scc_size = sz;
            }

            // EPaxos SOSP'13 tie-breaking inside an SCC: sort ascending by (seq, replica, slot)
            let mut members: Vec<(u32, InstanceId)> = scc
                .into_iter()
                .filter_map(|nx| {
                    let id = graph[nx];
                    let rec = instances.get(&id)?;
                    if rec.status == Status::Committed {
                        Some((rec.seq, id))
                    } else {
                        None
                    }
                })
                .collect();
            members.sort_unstable_by_key(|&(seq, id)| (seq, id.replica, id.slot));

            for (_seq, id) in members {
                if let Some(rec) = instances.get_mut(&id) {
                    if rec.status == Status::Executed {
                        continue;
                    }
                    let cmd = rec.cmd;
                    let res = self.apply_command(cmd);
                    rec.status = Status::Executed;
                    self.executed_count += 1;

                    // Fold read results into read_checksum (order-sensitive for conflicting reads)
                    if !cmd.is_write() && !matches!(cmd, Command::Noop) {
                        let mut buf = [0u8; 20];
                        buf[0] = id.replica;
                        buf[1..5].copy_from_slice(&id.slot.to_le_bytes());
                        buf[5..13].copy_from_slice(&res.to_le_bytes());
                        buf[13..20].copy_from_slice(&self.read_checksum.to_le_bytes()[..7]);
                        self.read_checksum = xxh3_64(&buf);
                    }
                }
            }
        }
    }

    fn apply_command(&mut self, cmd: Command) -> u64 {
        let len = self.kv.len();
        match cmd {
            Command::Put { key, val } => {
                let k = (key as usize) % len;
                let prev = self.kv[k];
                self.kv[k] = val;
                prev
            }
            Command::Get { key } => {
                let k = (key as usize) % len;
                self.kv[k]
            }
            Command::Add { key, delta } => {
                let k = (key as usize) % len;
                self.kv[k] = self.kv[k].wrapping_add(delta as u64);
                self.kv[k]
            }
            Command::Cas {
                key,
                expected,
                new_val,
            } => {
                let k = (key as usize) % len;
                if self.kv[k] == expected {
                    self.kv[k] = new_val;
                    1
                } else {
                    0
                }
            }
            Command::MultiPut { k1, v1, k2, v2 } => {
                let a = (k1 as usize) % len;
                let b = (k2 as usize) % len;
                self.kv[a] = v1;
                self.kv[b] = v2;
                v1 ^ v2
            }
            Command::RangeRead { lo, hi } => {
                let mut acc = 0x9E37_79B9_7F4A_7C15u64;
                for k in lo..=hi {
                    let v = self.kv[(k as usize) % len];
                    acc = acc.wrapping_mul(0xBF58_476D_1CE4_E5B9).wrapping_add(v);
                }
                acc
            }
            Command::Noop => 0,
        }
    }

    pub fn kv_hash(&self) -> u64 {
        let mut bytes = Vec::with_capacity(self.kv.len() * 8);
        for &v in &self.kv {
            bytes.extend_from_slice(&v.to_le_bytes());
        }
        xxh3_64(&bytes)
    }
}
