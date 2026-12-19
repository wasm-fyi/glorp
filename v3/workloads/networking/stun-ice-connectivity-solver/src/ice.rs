use crate::stun::{
    decode_stun, encode_stun, IpAddr, SockAddr, StunMessage, MSG_BINDING_ERR, MSG_BINDING_REQ,
    MSG_BINDING_RESP,
};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use std::collections::BinaryHeap;
use xxhash_rust::xxh64::xxh64;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CandType {
    Host,
    ServerReflexive,
    PeerReflexive,
    Relay,
}

impl CandType {
    fn type_pref(self) -> u32 {
        match self {
            CandType::Host => 126,
            CandType::PeerReflexive => 110,
            CandType::ServerReflexive => 100,
            CandType::Relay => 0,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Candidate {
    pub id: u16,
    pub component: u8,
    pub cand_type: CandType,
    pub local_pref: u16,
    pub priority: u32,
    pub foundation: u32,
    pub addr: SockAddr,
    pub base_addr: SockAddr,
}

impl Candidate {
    pub fn compute_priority(cand_type: CandType, local_pref: u16, component: u8) -> u32 {
        (cand_type.type_pref() << 24)
            | (u32::from(local_pref) << 8)
            | (256u32 - u32::from(component))
    }

    pub fn compute_foundation(cand_type: CandType, base: SockAddr, server_tag: u32) -> u32 {
        let mut raw = [0u8; 24];
        raw[0] = cand_type.type_pref() as u8;
        match base.ip {
            IpAddr::V4(b) => raw[1..5].copy_from_slice(&b),
            IpAddr::V6(b) => raw[1..17].copy_from_slice(&b),
        }
        raw[17..21].copy_from_slice(&server_tag.to_le_bytes());
        (xxh64(&raw, 0x51C3_8445) & 0xFFFF_FFFF) as u32
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PairState {
    Frozen,
    Waiting,
    InProgress,
    Succeeded,
    Failed,
}

#[derive(Clone, Copy, Debug)]
pub struct CandidatePair {
    pub idx: usize,
    pub local_idx: usize,
    pub remote_idx: usize,
    pub foundation_pair: u64,
    pub priority: u64,
    pub state: PairState,
    pub nominated: bool,
    pub rto_ticks: u16,
    pub retries: u8,
    pub rtt_ms: u16,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct HeapItem {
    priority: u64,
    pair_idx: usize,
    is_triggered: bool,
}

impl Ord for HeapItem {
    fn cmp(&self, other: &Self) -> core::cmp::Ordering {
        (self.is_triggered, self.priority, other.pair_idx)
            .cmp(&(other.is_triggered, other.priority, self.pair_idx))
    }
}

impl PartialOrd for HeapItem {
    fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

pub fn pair_priority(g: u32, d: u32) -> u64 {
    let min_p = u64::from(g.min(d));
    let max_p = u64::from(g.max(d));
    let tie = if g > d { 1u64 } else { 0u64 };
    (min_p << 32) | (max_p << 1) | tie
}

pub struct IceSessionResult {
    pub digest: u64,
    pub pairs_total: u32,
    pub pairs_succeeded: u32,
    pub pairs_failed: u32,
    pub checks_sent: u32,
    pub nominated_pair: Option<usize>,
}

fn gather_candidates(rng: &mut ChaCha8Rng, base_subnet: u8, num_ifaces: usize) -> Vec<Candidate> {
    let mut out = Vec::with_capacity(num_ifaces * 3);
    let mut id_counter = 1u16;
    for i in 0..num_ifaces {
        let is_v6 = (i & 1) == 1;
        let port = 40000 + (i as u16) * 17 + ((rng.next_u32() & 0x3F) as u16);
        let host_ip = if is_v6 {
            let mut b = [0x20, 0x01, 0x0d, 0xb8, base_subnet, i as u8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0];
            b[15] = (rng.next_u32() & 0xFE) as u8 | 1;
            IpAddr::V6(b)
        } else {
            IpAddr::V4([10, base_subnet, (i + 1) as u8, ((rng.next_u32() & 0x7F) + 2) as u8])
        };
        let host_addr = SockAddr { ip: host_ip, port };
        let lpref = (65535 - i * 1024) as u16;
        for comp in [1u8, 2u8] {
            let c_addr = SockAddr {
                ip: host_ip,
                port: port + u16::from(comp - 1),
            };
            out.push(Candidate {
                id: id_counter,
                component: comp,
                cand_type: CandType::Host,
                local_pref: lpref,
                priority: Candidate::compute_priority(CandType::Host, lpref, comp),
                foundation: Candidate::compute_foundation(CandType::Host, c_addr, 0),
                addr: c_addr,
                base_addr: c_addr,
            });
            id_counter += 1;

            // Server reflexive candidate behind NAT
            let srflx_ip = match host_ip {
                IpAddr::V4(b) => IpAddr::V4([198, 51, 100, (b[3] ^ 0x40) | 1]),
                IpAddr::V6(mut b) => {
                    b[0] = 0x26;
                    b[14] ^= 0x55;
                    IpAddr::V6(b)
                }
            };
            let srflx_addr = SockAddr {
                ip: srflx_ip,
                port: port + 10000 + u16::from(comp),
            };
            out.push(Candidate {
                id: id_counter,
                component: comp,
                cand_type: CandType::ServerReflexive,
                local_pref: lpref,
                priority: Candidate::compute_priority(CandType::ServerReflexive, lpref, comp),
                foundation: Candidate::compute_foundation(CandType::ServerReflexive, host_addr, 0x3478),
                addr: srflx_addr,
                base_addr: host_addr,
            });
            id_counter += 1;
        }

        // TURN Relay candidate (component 1)
        let relay_addr = SockAddr {
            ip: if is_v6 {
                IpAddr::V6([0x20, 0x01, 0x48, 0x60, 0, base_subnet, 0, 0, 0, 0, 0, 0, 0, 0, 0x88, i as u8])
            } else {
                IpAddr::V4([203, 0, 113, (10 + i) as u8])
            },
            port: 50000 + (i as u16) * 3,
        };
        out.push(Candidate {
            id: id_counter,
            component: 1,
            cand_type: CandType::Relay,
            local_pref: lpref / 2,
            priority: Candidate::compute_priority(CandType::Relay, lpref / 2, 1),
            foundation: Candidate::compute_foundation(CandType::Relay, relay_addr, 0x5455),
            addr: relay_addr,
            base_addr: relay_addr,
        });
        id_counter += 1;
    }
    out
}

#[inline(never)]
fn drive_checklist_fsm(
    pairs: &mut Vec<CandidatePair>,
    local: &[Candidate],
    remote: &[Candidate],
    heap: &mut BinaryHeap<HeapItem>,
    rng: &mut ChaCha8Rng,
    tie_breaker: u64,
    key: &[u8],
    tick: u32,
    checks_sent: &mut u32,
    digest: &mut u64,
) -> Option<usize> {
    if tick >= 64 {
        return None;
    }

    let Some(item) = heap.pop() else {
        return None;
    };
    let pidx = item.pair_idx;
    if pairs[pidx].state == PairState::Succeeded || pairs[pidx].state == PairState::Failed {
        return drive_checklist_fsm(
            pairs, local, remote, heap, rng, tie_breaker, key, tick + 1, checks_sent, digest,
        );
    }

    pairs[pidx].state = PairState::InProgress;
    *checks_sent += 1;

    let lc = local[pairs[pidx].local_idx];
    let rc = remote[pairs[pidx].remote_idx];
    let mut tx_id = [0u8; 12];
    rng.fill_bytes(&mut tx_id);

    let want_nominate = pairs[pidx].priority > (1u64 << 31) && lc.cand_type != CandType::Relay;
    let req = StunMessage {
        msg_type: MSG_BINDING_REQ,
        tx_id,
        username: format!("r{}:l{}", rc.id, lc.id).into_bytes(),
        priority: Some(Candidate::compute_priority(CandType::PeerReflexive, lc.local_pref, lc.component)),
        use_candidate: want_nominate,
        ice_controlling: Some(tie_breaker),
        ice_controlled: None,
        xor_mapped: None,
        error_code: None,
    };
    let req_wire = encode_stun(&req, key);
    let decoded_req = decode_stun(&req_wire, key).expect("valid stun req");

    // Simulate network path reachability + packet loss + role conflict
    let loss_roll = (rng.next_u32() % 100) as u8;
    let symmetric_nat_drop =
        lc.cand_type == CandType::Host && rc.cand_type == CandType::Host && (pidx % 5 == 0);
    let transient_loss = loss_roll < 18 && pairs[pidx].retries < 2;

    if symmetric_nat_drop {
        pairs[pidx].state = PairState::Failed;
        *digest = xxh64(&req_wire, *digest ^ 0xFA11);
    } else if transient_loss {
        pairs[pidx].retries += 1;
        pairs[pidx].rto_ticks *= 2;
        pairs[pidx].state = PairState::Waiting;
        heap.push(HeapItem {
            priority: pairs[pidx].priority,
            pair_idx: pidx,
            is_triggered: false,
        });
    } else {
        // Role conflict simulation on tick 3
        let is_conflict = tick == 3 && decoded_req.ice_controlling.is_some();
        let resp = if is_conflict {
            StunMessage {
                msg_type: MSG_BINDING_ERR,
                tx_id,
                username: Vec::new(),
                priority: None,
                use_candidate: false,
                ice_controlling: None,
                ice_controlled: Some(tie_breaker.wrapping_sub(1)),
                xor_mapped: None,
                error_code: Some(487),
            }
        } else {
            StunMessage {
                msg_type: MSG_BINDING_RESP,
                tx_id,
                username: Vec::new(),
                priority: None,
                use_candidate: false,
                ice_controlling: None,
                ice_controlled: None,
                xor_mapped: Some(lc.addr),
                error_code: None,
            }
        };
        let resp_wire = encode_stun(&resp, key);
        let decoded_resp = decode_stun(&resp_wire, key).expect("valid stun resp");
        *digest = xxh64(&resp_wire, *digest ^ pairs[pidx].priority);

        if decoded_resp.msg_type == MSG_BINDING_ERR {
            // Re-queue as triggered check after role switch
            pairs[pidx].state = PairState::Waiting;
            heap.push(HeapItem {
                priority: pairs[pidx].priority + 1,
                pair_idx: pidx,
                is_triggered: true,
            });
        } else {
            pairs[pidx].state = PairState::Succeeded;
            pairs[pidx].rtt_ms = 12 + ((rng.next_u32() % 45) as u16);
            // Unfreeze other pairs sharing the same foundation
            let fpair = pairs[pidx].foundation_pair;
            for other in pairs.iter_mut() {
                if other.foundation_pair == fpair && other.state == PairState::Frozen {
                    other.state = PairState::Waiting;
                    heap.push(HeapItem {
                        priority: other.priority,
                        pair_idx: other.idx,
                        is_triggered: false,
                    });
                }
            }
            if want_nominate && decoded_resp.xor_mapped.is_some() {
                pairs[pidx].nominated = true;
                return Some(pidx);
            }
        }
    }

    // Tail call into next checklist FSM tick
    drive_checklist_fsm(
        pairs, local, remote, heap, rng, tie_breaker, key, tick + 1, checks_sent, digest,
    )
}

pub fn run_ice_session(seed: u64, num_ifaces: usize) -> IceSessionResult {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let local = gather_candidates(&mut rng, 10, num_ifaces);
    let remote = gather_candidates(&mut rng, 20, num_ifaces);
    let key = b"ice-ufrag-pwd-session-key-8445";

    let mut pairs: Vec<CandidatePair> = Vec::new();
    for (li, lc) in local.iter().enumerate() {
        for (ri, rc) in remote.iter().enumerate() {
            let same_family = matches!(
                (lc.addr.ip, rc.addr.ip),
                (IpAddr::V4(_), IpAddr::V4(_)) | (IpAddr::V6(_), IpAddr::V6(_))
            );
            if lc.component == rc.component && same_family {
                let fpair = (u64::from(lc.foundation) << 32) | u64::from(rc.foundation);
                let prio = pair_priority(lc.priority, rc.priority);
                pairs.push(CandidatePair {
                    idx: 0,
                    local_idx: li,
                    remote_idx: ri,
                    foundation_pair: fpair,
                    priority: prio,
                    state: PairState::Frozen,
                    nominated: false,
                    rto_ticks: 5,
                    retries: 0,
                    rtt_ms: 0,
                });
            }
        }
    }

    // Sort pairs descending by RFC 8445 priority and prune redundant (base_addr, remote_addr) pairs
    pairs.sort_by(|a, b| b.priority.cmp(&a.priority));
    let mut pruned: Vec<CandidatePair> = Vec::with_capacity(pairs.len());
    for p in pairs {
        let base_ip = local[p.local_idx].base_addr;
        let rem_ip = remote[p.remote_idx].addr;
        let dup = pruned.iter().any(|existing| {
            local[existing.local_idx].base_addr == base_ip
                && remote[existing.remote_idx].addr == rem_ip
        });
        if !dup {
            pruned.push(p);
        }
    }
    let mut pairs = pruned;
    for (i, p) in pairs.iter_mut().enumerate() {
        p.idx = i;
    }

    // Unfreeze lowest-component pair per unique foundation pair
    let mut seen_foundations: Vec<u64> = Vec::new();
    let mut heap = BinaryHeap::new();
    for p in pairs.iter_mut() {
        if !seen_foundations.contains(&p.foundation_pair) {
            seen_foundations.push(p.foundation_pair);
            p.state = PairState::Waiting;
            heap.push(HeapItem {
                priority: p.priority,
                pair_idx: p.idx,
                is_triggered: false,
            });
        }
    }

    let tie_breaker = rng.next_u64();
    let mut checks_sent = 0u32;
    let mut digest = 0x8445_8489_0000_0001u64;
    let nominated = drive_checklist_fsm(
        &mut pairs,
        &local,
        &remote,
        &mut heap,
        &mut rng,
        tie_breaker,
        key,
        0,
        &mut checks_sent,
        &mut digest,
    );

    let mut succeeded = 0u32;
    let mut failed = 0u32;
    for p in &pairs {
        match p.state {
            PairState::Succeeded => succeeded += 1,
            PairState::Failed => failed += 1,
            _ => {}
        }
    }

    IceSessionResult {
        digest,
        pairs_total: pairs.len() as u32,
        pairs_succeeded: succeeded,
        pairs_failed: failed,
        checks_sent,
        nominated_pair: nominated,
    }
}
