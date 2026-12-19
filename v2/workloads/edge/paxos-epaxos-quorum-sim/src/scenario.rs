use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

use crate::network::{Message, Network};
use crate::replica::Replica;
use crate::types::{Command, InstanceId, ReplicaId, Status};

pub struct ScenarioReport {
    pub converged: bool,
    pub kv_hash: u64,
    pub total_executed: u64,
    pub fast_commits: u64,
    pub slow_commits: u64,
    pub recoveries_committed: u64,
    pub nontrivial_sccs: u64,
    pub max_scc_size: u32,
    pub msgs_sent: u64,
    pub read_checksum_xor: u64,
}

fn gen_command(rng: &mut ChaCha8Rng, num_keys: u16, hot_bias: bool, idx: u32) -> Command {
    let r = rng.next_u32();
    let pick_key = |rng: &mut ChaCha8Rng| -> u16 {
        if hot_bias && (rng.next_u32() % 100) < 82 {
            (rng.next_u32() % 4) as u16
        } else {
            (rng.next_u32() % num_keys as u32) as u16
        }
    };
    match r % 10 {
        0..=3 => Command::Put {
            key: pick_key(rng),
            val: ((idx as u64 + 1) << 16) ^ (rng.next_u32() as u64),
        },
        4..=5 => Command::Add {
            key: pick_key(rng),
            delta: ((rng.next_u32() % 97) as i64) - 25,
        },
        6 => {
            let k = pick_key(rng);
            Command::Cas {
                key: k,
                expected: (rng.next_u32() % 4) as u64,
                new_val: 0xCA50_0000u64 | idx as u64,
            }
        }
        7 => {
            let k1 = pick_key(rng);
            let k2 = (k1 + 1 + (rng.next_u32() % 3) as u16) % num_keys;
            Command::MultiPut {
                k1,
                v1: 0xAA00_0000u64 | idx as u64,
                k2,
                v2: 0xBB00_0000u64 | (idx as u64 * 3),
            }
        }
        8 => {
            let lo = if hot_bias {
                0
            } else {
                (rng.next_u32() % (num_keys as u32 - 4)) as u16
            };
            Command::RangeRead { lo, hi: lo + 3 }
        }
        _ => Command::Get {
            key: pick_key(rng),
        },
    }
}

pub fn run_scenario(
    seed: u64,
    num_replicas: usize,
    num_keys: usize,
    num_cmds: u32,
    hot_bias: bool,
    inter_arrival: u64,
    crash_replica0_at: Option<u64>,
) -> ScenarioReport {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut net = Network::new(num_replicas);
    let mut replicas: Vec<Replica> = (0..num_replicas as ReplicaId)
        .map(|id| Replica::new(id, num_replicas, num_keys))
        .collect();

    // Schedule client commands across all replicas
    for i in 0..num_cmds {
        let cmd = gen_command(&mut rng, num_keys as u16, hot_bias, i);
        let leader = (i as usize % num_replicas) as ReplicaId;
        let tick = (i as u64) * inter_arrival + (rng.next_u32() % 5) as u64;
        net.schedule_at(tick, leader, Message::ClientSubmit { cmd });
    }

    let mut crashed_triggered = false;
    let mut recovery_swept = false;
    let max_steps: u64 = 250_000;
    let mut steps: u64 = 0;

    while let Some(ev) = net.pop_next() {
        steps += 1;
        if steps > max_steps {
            break;
        }
        if let Some(ct) = crash_replica0_at {
            if !crashed_triggered && net.now >= ct {
                crashed_triggered = true;
                net.crashed[0] = true;
            }
        }
        let target = ev.to as usize;
        replicas[target].handle_message(ev.msg, &mut net, &mut rng);

        // Once the network drains after a crash, sweep any uncommitted instances known to survivors
        if net.is_empty() && crashed_triggered && !recovery_swept {
            recovery_swept = true;
            let mut stalled: Vec<InstanceId> = Vec::new();
            for r in 0..num_replicas {
                if net.crashed[r] {
                    continue;
                }
                for (&id, rec) in &replicas[r].instances {
                    if rec.status != Status::Executed && !stalled.contains(&id) {
                        stalled.push(id);
                    }
                }
            }
            // Also check slots created on crashed replica 0 before crash that peers saw
            for (idx, inst) in stalled.into_iter().enumerate() {
                let coordinator = (1 + (idx % (num_replicas - 1))) as ReplicaId;
                net.schedule_at(
                    net.now + 10 + (idx as u64) * 5,
                    coordinator,
                    Message::RecoveryCheck { inst },
                );
            }
        }
    }

    // Final execution pass on every healthy replica
    for r in 0..num_replicas {
        if !net.crashed[r] {
            replicas[r].try_execute(&mut net);
        }
    }

    // Verify linearizable KV state convergence across ALL non-crashed replicas!
    let mut ref_hash: Option<u64> = None;
    let mut converged = true;
    let mut total_executed = 0u64;
    let mut fast_commits = 0u64;
    let mut slow_commits = 0u64;
    let mut recoveries_committed = 0u64;
    let mut nontrivial_sccs = 0u64;
    let mut max_scc_size = 0u32;
    let mut read_xor = 0u64;

    for r in 0..num_replicas {
        if net.crashed[r] {
            continue;
        }
        let kh = replicas[r].executor.kv_hash();
        match ref_hash {
            None => ref_hash = Some(kh),
            Some(h) if h != kh => converged = false,
            _ => {}
        }
        total_executed += replicas[r].executor.executed_count;
        fast_commits += replicas[r].metrics.fast_commits;
        slow_commits += replicas[r].metrics.slow_commits;
        recoveries_committed += replicas[r].metrics.recoveries_committed;
        nontrivial_sccs += replicas[r].executor.nontrivial_sccs;
        if replicas[r].executor.max_scc_size > max_scc_size {
            max_scc_size = replicas[r].executor.max_scc_size;
        }
        read_xor ^= replicas[r].executor.read_checksum;
    }

    ScenarioReport {
        converged,
        kv_hash: ref_hash.unwrap_or(0),
        total_executed,
        fast_commits,
        slow_commits,
        recoveries_committed,
        nontrivial_sccs,
        max_scc_size,
        msgs_sent: net.msgs_sent,
        read_checksum_xor: read_xor,
    }
}
