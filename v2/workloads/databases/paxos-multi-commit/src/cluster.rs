use core::arch::wasm32::*;
use rustc_hash::FxHashMap;
use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64;

use crate::acceptor::{Acceptor, Phase1bReply, Phase2bReply};
use crate::ballot::{Ballot, CommandValue, PaxosOp, NUM_NODES};
use crate::proposer::{Proposer, ProposerPhase};

pub enum NetPacket {
    Prepare {
        from_proposer: usize,
        to_acceptor: usize,
        ballot: Ballot,
        from_slot: u64,
        deliver_tick: u32,
    },
    PromiseOrNack {
        to_proposer: usize,
        reply: Phase1bReply,
        deliver_tick: u32,
    },
    Accept {
        from_proposer: usize,
        to_acceptor: usize,
        ballot: Ballot,
        slot: u64,
        value: CommandValue,
        deliver_tick: u32,
    },
    AcceptedOrNack {
        to_proposer: usize,
        reply: Phase2bReply,
        deliver_tick: u32,
    },
    CommitNotice {
        to_acceptor: usize,
        slot: u64,
        value: CommandValue,
        deliver_tick: u32,
    },
}

struct SplitMix64(u64);

impl SplitMix64 {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }
}

pub fn simd_digest_acceptors(acceptors: &[Acceptor; NUM_NODES]) -> u64 {
    let mut acc = u32x4(0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f);
    let mul = u32x4_splat(0x45d9f3b);
    for a in acceptors {
        let d = a.fsm.digest();
        let v = u32x4(
            d as u32,
            (d >> 32) as u32,
            a.window_base as u32,
            a.promised_ballot.round,
        );
        acc = u32x4_mul(v128_xor(acc, v), mul);
    }
    let w0 = u32x4_extract_lane::<0>(acc) as u64;
    let w1 = u32x4_extract_lane::<1>(acc) as u64;
    let w2 = u32x4_extract_lane::<2>(acc) as u64;
    let w3 = u32x4_extract_lane::<3>(acc) as u64;
    (w0 | (w1 << 32)) ^ ((w2 | (w3 << 32)).wrapping_mul(0x9e3779b97f4a7c15))
}

pub fn run_paxos_scenario(seed: u64) -> Result<u64, u64> {
    let mut rng = SplitMix64(seed);
    let mut acceptors: [Acceptor; NUM_NODES] = core::array::from_fn(Acceptor::new);
    let mut proposers: [Proposer; 2] = [Proposer::new(0), Proposer::new(1)];
    let mut queue: SmallVec<[NetPacket; 128]> = SmallVec::new();
    let mut global_committed: FxHashMap<u64, CommandValue> = FxHashMap::default();

    // Seed an intentional out-of-order partial Phase-2a history (holes at slots 2 and 4!)
    // across quorums before Proposer 0 runs Phase-1a/1b recovery!
    let b_init = Ballot { round: 1, node_id: 9 };
    let v1 = CommandValue { client_id: 1, seq: 1, op: PaxosOp::Put, key: 10, val: 100 };
    let v3 = CommandValue { client_id: 1, seq: 2, op: PaxosOp::Add, key: 10, val: 42 };
    let v5 = CommandValue { client_id: 2, seq: 1, op: PaxosOp::Put, key: 22, val: -77 };
    for a in &mut acceptors[0..3] {
        let _ = a.on_accept(b_init, 1, v1);
        let _ = a.on_accept(b_init, 3, v3);
        let _ = a.on_accept(b_init, 5, v5);
    }

    // Proposer 0 starts Phase-1a recovery from slot 1
    let b0 = proposers[0].start_prepare(1, 1);
    for aid in 0..NUM_NODES {
        queue.push(NetPacket::Prepare {
            from_proposer: 0,
            to_acceptor: aid,
            ballot: b0,
            from_slot: 1,
            deliver_tick: 1 + (aid as u32 & 1),
        });
    }

    let mut isolated_mask: u8 = 0;
    let mut active_leader: usize = 0;
    let mut seq_gen: u32 = 10;

    for tick in 1u32..=650 {
        // Phase schedule:
        // - Ticks 40..220: steady pipelined commands on Proposer 0
        // - Tick 220: Proposer 1 preempts Proposer 0 with higher ballot while Acceptor 4 is partitioned
        // - Ticks 250..450: Proposer 1 drives pipelined commits with occasional packet drops
        // - Tick 450..650: Heal partition, Proposer 0 preempts back or Proposer 1 finishes, broadcast commits
        if tick == 220 {
            isolated_mask = 1u8 << 4;
            let b1 = proposers[1].start_prepare(proposers[0].ballot.round + 1, 1);
            active_leader = 1;
            for aid in 0..NUM_NODES {
                queue.push(NetPacket::Prepare {
                    from_proposer: 1,
                    to_acceptor: aid,
                    ballot: b1,
                    from_slot: 1,
                    deliver_tick: tick + 1,
                });
            }
        } else if tick == 380 {
            isolated_mask = 0;
            // Dueling preemption by Proposer 0
            let b0_new = proposers[0].start_prepare(proposers[1].ballot.round + 1, 1);
            active_leader = 0;
            for aid in 0..NUM_NODES {
                queue.push(NetPacket::Prepare {
                    from_proposer: 0,
                    to_acceptor: aid,
                    ballot: b0_new,
                    from_slot: 1,
                    deliver_tick: tick + 1,
                });
            }
        }

        // Submit client commands to current active proposer
        if tick >= 20 && tick <= 520 && (tick % 4) == 0 {
            let r = rng.next();
            let op = match r % 3 {
                0 => PaxosOp::Put,
                1 => PaxosOp::Add,
                _ => PaxosOp::Delete,
            };
            seq_gen += 1;
            let cmd = CommandValue {
                client_id: (r & 7) as u32 + 1,
                seq: seq_gen,
                op,
                key: ((r >> 8) & 63) as u32,
                val: ((r >> 16) & 0xFFFF) as i64 - 5000,
            };
            proposers[active_leader].enqueue_client(cmd);
            if proposers[active_leader].phase == ProposerPhase::Leading {
                let mut out = SmallVec::new();
                proposers[active_leader].drain_client_pipeline(&mut out);
                let bal = proposers[active_leader].ballot;
                for (slot, val) in out {
                    for aid in 0..NUM_NODES {
                        queue.push(NetPacket::Accept {
                            from_proposer: active_leader,
                            to_acceptor: aid,
                            ballot: bal,
                            slot,
                            value: val,
                            deliver_tick: tick + 1 + (rng.next() as u32 & 1),
                        });
                    }
                }
            }
        }

        // Periodically rebroadcast committed log entries so lagging/healed acceptors catch up
        if tick == 420 || tick == 580 || tick == 630 {
            for (&slot, &val) in &global_committed {
                for aid in 0..NUM_NODES {
                    if acceptors[aid].window_base <= slot {
                        queue.push(NetPacket::CommitNotice {
                            to_acceptor: aid,
                            slot,
                            value: val,
                            deliver_tick: tick + 1,
                        });
                    }
                }
            }
        }

        // Drain due packets
        let mut i = 0;
        while i < queue.len() {
            let due = match &queue[i] {
                NetPacket::Prepare { deliver_tick, .. }
                | NetPacket::PromiseOrNack { deliver_tick, .. }
                | NetPacket::Accept { deliver_tick, .. }
                | NetPacket::AcceptedOrNack { deliver_tick, .. }
                | NetPacket::CommitNotice { deliver_tick, .. } => *deliver_tick <= tick,
            };
            if !due {
                i += 1;
                continue;
            }
            let pkt = queue.swap_remove(i);
            match pkt {
                NetPacket::Prepare {
                    from_proposer,
                    to_acceptor,
                    ballot,
                    from_slot,
                    ..
                } => {
                    if (isolated_mask & (1u8 << to_acceptor)) != 0 {
                        continue;
                    }
                    let reply = acceptors[to_acceptor].on_prepare(ballot, from_slot);
                    queue.push(NetPacket::PromiseOrNack {
                        to_proposer: from_proposer,
                        reply,
                        deliver_tick: tick + 1,
                    });
                }
                NetPacket::PromiseOrNack {
                    to_proposer, reply, ..
                } => {
                    let props = proposers[to_proposer].on_phase1b(reply);
                    let bal = proposers[to_proposer].ballot;
                    for (slot, val) in props {
                        for aid in 0..NUM_NODES {
                            queue.push(NetPacket::Accept {
                                from_proposer: to_proposer,
                                to_acceptor: aid,
                                ballot: bal,
                                slot,
                                value: val,
                                deliver_tick: tick + 1,
                            });
                        }
                    }
                }
                NetPacket::Accept {
                    from_proposer,
                    to_acceptor,
                    ballot,
                    slot,
                    value,
                    ..
                } => {
                    if (isolated_mask & (1u8 << to_acceptor)) != 0 {
                        continue;
                    }
                    let reply = acceptors[to_acceptor].on_accept(ballot, slot, value);
                    queue.push(NetPacket::AcceptedOrNack {
                        to_proposer: from_proposer,
                        reply,
                        deliver_tick: tick + 1,
                    });
                }
                NetPacket::AcceptedOrNack {
                    to_proposer, reply, ..
                } => {
                    if let Some((slot, val)) = proposers[to_proposer].on_phase2b(reply) {
                        // Safety check: no two different values ever committed for the same slot!
                        if let Some(prev) = global_committed.get(&slot) {
                            if *prev != val {
                                return Err(0xDEAD_2002);
                            }
                        } else {
                            global_committed.insert(slot, val);
                        }
                        for aid in 0..NUM_NODES {
                            queue.push(NetPacket::CommitNotice {
                                to_acceptor: aid,
                                slot,
                                value: val,
                                deliver_tick: tick + 1,
                            });
                        }
                    }
                    if proposers[to_proposer].phase == ProposerPhase::Leading {
                        let mut out = SmallVec::new();
                        proposers[to_proposer].drain_client_pipeline(&mut out);
                        let bal = proposers[to_proposer].ballot;
                        for (slot, val) in out {
                            for aid in 0..NUM_NODES {
                                queue.push(NetPacket::Accept {
                                    from_proposer: to_proposer,
                                    to_acceptor: aid,
                                    ballot: bal,
                                    slot,
                                    value: val,
                                    deliver_tick: tick + 1,
                                });
                            }
                        }
                    }
                }
                NetPacket::CommitNotice {
                    to_acceptor,
                    slot,
                    value,
                    ..
                } => {
                    if (isolated_mask & (1u8 << to_acceptor)) != 0 {
                        continue;
                    }
                    acceptors[to_acceptor].on_commit(slot, value)?;
                }
            }
        }
    }

    // Verify all 5 acceptors converged to exact same KV state machine digest!
    let d0 = acceptors[0].fsm.digest();
    for a in &acceptors[1..] {
        if a.fsm.digest() != d0 {
            return Err(0xDEAD_3003);
        }
    }
    if acceptors[0].fsm.noops_skipped < 2 {
        return Err(0xDEAD_4004);
    }

    let simd_d = simd_digest_acceptors(&acceptors);
    let mut final_buf = [0u8; 40];
    final_buf[0..8].copy_from_slice(&d0.to_le_bytes());
    final_buf[8..16].copy_from_slice(&simd_d.to_le_bytes());
    final_buf[16..24].copy_from_slice(&acceptors[0].window_base.to_le_bytes());
    final_buf[24..28].copy_from_slice(&proposers[0].holes_filled.to_le_bytes());
    final_buf[28..32].copy_from_slice(&proposers[0].commits_emitted.to_le_bytes());
    final_buf[32..36].copy_from_slice(&proposers[1].commits_emitted.to_le_bytes());
    final_buf[36..40].copy_from_slice(&acceptors[0].preemptions_sent.to_le_bytes());
    Ok(xxh3_64(&final_buf))
}
