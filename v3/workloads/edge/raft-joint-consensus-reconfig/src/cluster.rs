use std::collections::VecDeque;

use crate::config::Configuration;
use crate::node::{RaftNode, Role};
use crate::rpc::RpcMessage;
use crate::state_machine::KvCommand;
use crate::storage_ffi;

pub struct ClusterSim {
    pub nodes: Vec<RaftNode>,
    pub queue: VecDeque<RpcMessage>,
    pub blocked_links: [[bool; 8]; 8],
    pub tick: u64,
    pub messages_delivered: u64,
    pub messages_dropped: u64,
}

impl ClusterSim {
    pub fn new() -> Self {
        let init_cfg = Configuration::simple(&[1, 2, 3]);
        let mut nodes = Vec::with_capacity(8);
        // Index 0 is unused sentinel; real cluster nodes are 1..=7
        for id in 0..8u8 {
            let timeout = 15 + (id as u64) * 3;
            nodes.push(RaftNode::new(id, init_cfg.clone(), timeout));
        }
        Self {
            nodes,
            queue: VecDeque::new(),
            blocked_links: [[false; 8]; 8],
            tick: 1,
            messages_delivered: 0,
            messages_dropped: 0,
        }
    }

    pub fn isolate_node(&mut self, id: u8) {
        for other in 1..8usize {
            if other != id as usize {
                self.blocked_links[id as usize][other] = true;
                self.blocked_links[other][id as usize] = true;
            }
        }
    }

    pub fn heal_all(&mut self) {
        self.blocked_links = [[false; 8]; 8];
    }

    pub fn drain(&mut self, max_steps: usize) {
        let mut steps = 0;
        let mut out = Vec::new();
        while let Some(msg) = self.queue.pop_front() {
            if steps >= max_steps {
                break;
            }
            steps += 1;
            self.tick += 1;
            let from = msg.from_node() as usize;
            let to = msg.to_node() as usize;
            if self.blocked_links[from][to] {
                self.messages_dropped += 1;
                continue;
            }
            self.messages_delivered += 1;
            out.clear();
            self.nodes[to].handle_message(msg, self.tick, &mut out);
            for m in out.drain(..) {
                self.queue.push_back(m);
            }
        }
    }

    pub fn find_leader(&self, candidates: &[u8]) -> Option<u8> {
        let mut best: Option<(u8, u64)> = None;
        for &id in candidates {
            let n = &self.nodes[id as usize];
            if n.role == Role::Leader {
                match best {
                    None => best = Some((id, n.current_term)),
                    Some((_, t)) if n.current_term >= t => best = Some((id, n.current_term)),
                    _ => {}
                }
            }
        }
        best.map(|(id, _)| id)
    }

    pub fn heartbeat_leader(&mut self, leader: u8) {
        let mut out = Vec::new();
        self.nodes[leader as usize].broadcast_append_entries(&mut out);
        for m in out {
            self.queue.push_back(m);
        }
        self.drain(256);
    }

    pub fn submit(&mut self, leader: u8, cmd: KvCommand) {
        let mut out = Vec::new();
        let ok = self.nodes[leader as usize].propose_command(cmd, &mut out);
        assert!(ok);
        for m in out {
            self.queue.push_back(m);
        }
        self.drain(256);
    }
}

pub fn run_raft_joint_consensus_benchmark() -> u64 {
    storage_ffi::reset_all();
    let mut sim = ClusterSim::new();

    // === Phase 1: Initial PreVote + RequestVote Election on [1, 2, 3] ===
    let mut init_msgs = Vec::new();
    sim.tick = 40;
    sim.nodes[1].start_prevote(sim.tick, &mut init_msgs);
    for m in init_msgs {
        sim.queue.push_back(m);
    }
    sim.drain(256);
    let leader1 = sim.find_leader(&[1, 2, 3]).expect("phase 1 leader");
    let term_after_p1 = sim.nodes[leader1 as usize].current_term;
    assert_eq!(term_after_p1, 1);

    // Replicate 20 Edge KV & routing commands across [1, 2, 3]
    for i in 0..20u32 {
        let cmd = match i % 4 {
            0 => KvCommand::Put {
                key: format!("edge/route/{}", i),
                val: format!("origin-us-{}.internal", i % 5),
            },
            1 => KvCommand::IncCounter {
                key: "global_rps_budget".to_string(),
                delta: (i as i64 + 1) * 25,
            },
            2 => KvCommand::SetRouteWeight {
                route: format!("canary-{}", i % 6),
                weight: 10 + (i * 7) % 90,
            },
            _ => KvCommand::Cas {
                key: format!("edge/route/{}", i.saturating_sub(3)),
                expected: format!("origin-us-{}.internal", (i.saturating_sub(3)) % 5),
                new_val: format!("origin-eu-{}.internal", i % 5),
            },
        };
        sim.submit(leader1, cmd);
    }
    sim.heartbeat_leader(leader1);

    // === Phase 2: Partition Node 3 & Verify PreVote Leader Disruption Guard ===
    let isolated = if leader1 == 3 { 2 } else { 3 };
    sim.isolate_node(isolated);
    // Leader refreshes heartbeat lease on healthy majority
    sim.heartbeat_leader(leader1);
    // Isolated node tries PreVote 3 times -> blocked/rejected without bumping term!
    for _ in 0..3 {
        let mut pmsgs = Vec::new();
        sim.nodes[isolated as usize].start_prevote(sim.tick + 1, &mut pmsgs);
        for m in pmsgs {
            sim.queue.push_back(m);
        }
        sim.drain(64);
    }
    // Heal network: send one direct PreVote probe while leader lease is still fresh -> must be rejected!
    sim.heal_all();
    {
        let mut probe = Vec::new();
        sim.nodes[isolated as usize].start_prevote(sim.tick + 1, &mut probe);
        for m in probe {
            sim.queue.push_back(m);
        }
        sim.drain(128);
    }
    // Leader MUST remain undefeated at the exact same term (PreVote prevented disruption!)
    assert_eq!(sim.nodes[leader1 as usize].role, Role::Leader);
    assert_eq!(sim.nodes[leader1 as usize].current_term, term_after_p1);
    assert!(
        sim.nodes[1].prevotes_rejected_lease
            + sim.nodes[2].prevotes_rejected_lease
            + sim.nodes[3].prevotes_rejected_lease
            >= 1
    );

    // Replicate 8 more commands & catch up isolated follower
    for i in 20..28u32 {
        sim.submit(
            leader1,
            KvCommand::Put {
                key: format!("waf/rule/{}", i),
                val: format!("enforce-v{}", i % 3),
            },
        );
    }
    sim.heartbeat_leader(leader1);

    // === Phase 3: Snapshot Compaction + Two-Phase Joint Consensus Scale-Out [1,2,3] -> [1,2,3,4,5] ===
    // Leader snapshots KV state into Memory 2 ($snap_mem) & compacts Memory 1 ($log_mem)
    sim.nodes[leader1 as usize].take_snapshot();
    assert!(sim.nodes[leader1 as usize].snapshot_index >= 25);

    // Propose joint consensus C_old,new = ([1,2,3], [1,2,3,4,5])
    {
        let mut rmsgs = Vec::new();
        let ok = sim.nodes[leader1 as usize].propose_joint_reconfig(&[1, 2, 3, 4, 5], &mut rmsgs);
        assert!(ok);
        // Verify overlapping reconfig is strictly rejected while in C_old,new!
        let overlap_ok = sim.nodes[leader1 as usize].propose_joint_reconfig(&[1, 2, 4], &mut rmsgs);
        assert!(!overlap_ok);
        for m in rmsgs {
            sim.queue.push_back(m);
        }
        sim.drain(512);
    }
    // Pump heartbeats so Nodes 4 & 5 receive chunked snapshots from Memory 2 + finalize C_new!
    for _ in 0..4 {
        sim.heartbeat_leader(leader1);
    }
    assert!(!sim.nodes[leader1 as usize].config.is_joint());
    assert_eq!(sim.nodes[leader1 as usize].config.voters_old, vec![1, 2, 3, 4, 5]);
    assert!(sim.nodes[4].snapshots_installed >= 1);
    assert!(sim.nodes[5].snapshots_installed >= 1);

    // === Phase 4: Replicate 20 More Commands with Partitioned Node 5 -> Snapshot Catch-Up ===
    sim.isolate_node(5);
    for i in 28..48u32 {
        let cmd = if i % 3 == 0 {
            KvCommand::Delete {
                key: format!("edge/route/{}", (i - 28) % 12),
            }
        } else {
            KvCommand::IncCounter {
                key: format!("pop_hits_{}", i % 4),
                delta: (i as i64) * 11,
            }
        };
        sim.submit(leader1, cmd);
    }
    sim.nodes[leader1 as usize].take_snapshot();
    sim.heal_all();
    for _ in 0..4 {
        sim.heartbeat_leader(leader1);
    }
    assert!(sim.nodes[5].snapshots_installed >= 2);

    // === Phase 5: Leader Failover & Membership Rotation [1,2,3,4,5] -> [3,4,5,6,7] ===
    // Isolate leader1 to simulate hard crash; advance tick past election lease timeout
    sim.isolate_node(leader1);
    sim.tick += 200;
    {
        let mut emsgs = Vec::new();
        let challenger = if leader1 == 4 { 3 } else { 4 };
        sim.nodes[challenger as usize].start_prevote(sim.tick, &mut emsgs);
        for m in emsgs {
            sim.queue.push_back(m);
        }
        sim.drain(512);
    }
    let leader2 = sim.find_leader(&[2, 3, 4, 5]).expect("phase 5 failover leader");
    assert_ne!(leader2, leader1);

    // Replicate 10 post-failover commands
    for i in 48..58u32 {
        sim.submit(
            leader2,
            KvCommand::Put {
                key: format!("post_failover/{}", i),
                val: format!("term-{}-ok", sim.nodes[leader2 as usize].current_term),
            },
        );
    }
    sim.nodes[leader2 as usize].take_snapshot();

    // Rotate cluster membership [1,2,3,4,5] -> [3,4,5,6,7] via two-phase Joint Consensus!
    sim.heal_all();
    {
        let mut rmsgs = Vec::new();
        let ok = sim.nodes[leader2 as usize].propose_joint_reconfig(&[3, 4, 5, 6, 7], &mut rmsgs);
        assert!(ok);
        for m in rmsgs {
            sim.queue.push_back(m);
        }
        sim.drain(1024);
    }
    for _ in 0..5 {
        if sim.nodes[leader2 as usize].role == Role::Leader {
            sim.heartbeat_leader(leader2);
        }
    }

    // If leader2 was Node 2 (removed from [3,4,5,6,7]), it stepped down -> elect leader among [3,4,5,6,7]
    let final_leader = match sim.find_leader(&[3, 4, 5, 6, 7]) {
        Some(l) => l,
        None => {
            sim.tick += 200;
            let mut emsgs = Vec::new();
            sim.nodes[3].start_prevote(sim.tick, &mut emsgs);
            for m in emsgs {
                sim.queue.push_back(m);
            }
            sim.drain(512);
            sim.find_leader(&[3, 4, 5, 6, 7]).expect("final leader")
        }
    };

    // Final batch of commands on rotated cluster [3,4,5,6,7]
    for i in 58..70u32 {
        sim.submit(
            final_leader,
            KvCommand::SetRouteWeight {
                route: format!("edge-mesh-{}", i % 5),
                weight: 50 + i,
            },
        );
    }
    for _ in 0..4 {
        sim.heartbeat_leader(final_leader);
    }

    // === Phase 6: Strict Raft Safety Verification + Native Wasm 3.0 Exception Trap Probes ===
    let expected_digest = sim.nodes[final_leader as usize].sm.state_digest();
    let expected_applied = sim.nodes[final_leader as usize].sm.last_applied;
    for &id in &[3u8, 4, 5, 6, 7] {
        let n = &sim.nodes[id as usize];
        assert_eq!(n.config.voters_old, vec![3, 4, 5, 6, 7]);
        assert!(!n.config.is_joint());
        assert_eq!(n.sm.last_applied, expected_applied);
        assert_eq!(n.sm.state_digest(), expected_digest);
    }

    // Exercise all 4 Wasm 3.0 native storage invariant exception traps cleanly!
    let rc_term = storage_ffi::guard_term(final_leader, 0); // term regression trap
    assert_eq!(rc_term, -1);
    let rc_gap = storage_ffi::wal_append(final_leader, 99999, 1, b"gap-probe"); // log gap trap
    assert_eq!(rc_gap, -2);
    let rc_crc = storage_ffi::guard_crc(final_leader, 1, 0x11223344, 0x55667788); // CRC corrupt trap
    assert_eq!(rc_crc, -3);
    let rc_snap = storage_ffi::snap_write_chunk(final_leader, 99, b"oob-chunk"); // snapshot OOB trap
    assert_eq!(rc_snap, -4);
    assert!(storage_ffi::exn_count() >= 4);

    // Tail-recursive WAL lookup & snapshot chunk chain digest across Memory 1 & Memory 2
    let mut acc: u64 = 0xcbf29ce484222325;
    let mix = |h: u64, v: u64| -> u64 {
        let x = (h ^ v).wrapping_mul(0x100000001b3);
        x ^ (x >> 31)
    };
    acc = mix(acc, expected_digest);
    acc = mix(acc, expected_applied);
    acc = mix(acc, sim.messages_delivered);
    acc = mix(acc, sim.messages_dropped);
    acc = mix(acc, storage_ffi::stats_digest());
    for id in 1..=7u8 {
        let n = &sim.nodes[id as usize];
        acc = mix(acc, n.current_term);
        acc = mix(acc, n.sm.state_digest());
        acc = mix(acc, n.joint_transitions);
        acc = mix(acc, n.snapshots_taken);
        acc = mix(acc, n.snapshots_installed);
        acc = mix(acc, storage_ffi::snap_chain_digest(id));
        let slot = storage_ffi::wal_find_slot(id, n.last_log_index());
        acc = mix(acc, (slot as i64) as u64);
    }
    acc
}
