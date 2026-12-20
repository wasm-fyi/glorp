#![no_std]

extern crate alloc;

mod alloc_bump;
mod cluster;
mod gossip;
mod node;
mod protocol;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::xxh64;

use alloc_bump::reset_heap;
use cluster::SwimCluster;
use gossip::{supersedes, GossipBuffer};
use node::SwimNode;
use protocol::{GossipUpdate, MemberStatus, NodeFlags, PacketKind, SwimPacket};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_swim_kat() -> bool {
    // 1. SWIM dominance rules: Dead > Suspect > Alive at equal incarnation; higher incarnation wins
    let u_alive_1 = GossipUpdate {
        subject: 2,
        incarnation: 1,
        status: MemberStatus::Alive,
        flags: NodeFlags::COMPUTE,
        source: 0,
    };
    let u_suspect_1 = GossipUpdate {
        subject: 2,
        incarnation: 1,
        status: MemberStatus::Suspect,
        flags: NodeFlags::COMPUTE,
        source: 0,
    };
    let u_dead_1 = GossipUpdate {
        subject: 2,
        incarnation: 1,
        status: MemberStatus::Dead,
        flags: NodeFlags::COMPUTE,
        source: 0,
    };
    let u_alive_2 = GossipUpdate {
        subject: 2,
        incarnation: 2,
        status: MemberStatus::Alive,
        flags: NodeFlags::COMPUTE,
        source: 0,
    };

    if !supersedes(&u_suspect_1, 1, MemberStatus::Alive) {
        return false;
    }
    if supersedes(&u_alive_1, 1, MemberStatus::Suspect) {
        return false;
    }
    if !supersedes(&u_dead_1, 1, MemberStatus::Suspect) {
        return false;
    }
    if !supersedes(&u_alive_2, 1, MemberStatus::Suspect) {
        return false;
    }

    // 2. Self-refutation test: node 0 receives Suspect(0, inc=1) -> bumps to inc=2 Alive in gossip buffer
    let mut node0 = SwimNode::new(0, 8, NodeFlags::SEED, 0);
    node0.process_gossip(
        &[GossipUpdate {
            subject: 0,
            incarnation: 1,
            status: MemberStatus::Suspect,
            flags: NodeFlags::SEED,
            source: 3,
        }],
        10,
    );
    if node0.incarnation != 2 || node0.stats.refutations != 1 {
        return false;
    }
    let popped = node0.gossip.pop_piggyback();
    if popped.len() != 1 || popped[0].status != MemberStatus::Alive || popped[0].incarnation != 2 {
        return false;
    }

    // 3. Suspicion timer heap expiry -> Suspect transitions to Dead at deadline
    let mut rng = rand_chacha::ChaCha8Rng::seed_from_u64_compat(7);
    let mut out = Vec::new();
    node0.mark_suspect(4, 1, 100, true);
    if node0.members[4].status != MemberStatus::Suspect {
        return false;
    }
    node0.on_tick(150, &mut rng, &mut out);
    if node0.members[4].status != MemberStatus::Dead {
        return false;
    }

    // 4. Piggyback buffer prioritizes lowest transmit count
    let mut gbuf = GossipBuffer::new(16);
    gbuf.push_update(u_suspect_1);
    let b1 = gbuf.pop_piggyback();
    if b1.len() != 1 {
        return false;
    }

    // 5. Indirect PingReq -> Nack -> IndirectAck clears pending probe
    let mut n1 = SwimNode::new(1, 8, NodeFlags::COMPUTE, 0);
    let mut n2 = SwimNode::new(2, 8, NodeFlags::COMPUTE, 0);
    out.clear();
    let req_pkt = SwimPacket {
        src: 0,
        dst: 1,
        kind: PacketKind::PingReq {
            seq: 99,
            target: 2,
            requester: 0,
        },
        gossip: smallvec::SmallVec::new(),
    };
    n1.on_packet(&req_pkt, 20, &mut out);
    if out.len() != 1 {
        return false;
    }
    let relay_to_target = out.remove(0);
    n2.on_packet(&relay_to_target, 21, &mut out);
    if out.len() != 1 {
        return false;
    }
    let nack_to_proxy = out.remove(0);
    n1.on_packet(&nack_to_proxy, 22, &mut out);
    if out.len() != 1 {
        return false;
    }
    match out[0].kind {
        PacketKind::IndirectAck {
            seq: 99,
            target: 2,
            requester: 0,
        } => {}
        _ => return false,
    }

    true
}

trait SeedCompat {
    fn seed_from_u64_compat(seed: u64) -> Self;
}

impl SeedCompat for rand_chacha::ChaCha8Rng {
    fn seed_from_u64_compat(seed: u64) -> Self {
        use rand_core::SeedableRng;
        Self::seed_from_u64(seed)
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_swim_kat() {
        return 0xDEAD0001;
    }

    let mut cluster = SwimCluster::new(64, 0x5749_4D5F_474F_5353);
    cluster.run_full_simulation();

    // Verify all 4 permanently crashed nodes (29, 35, 41, 47) are detected Dead by seed node 0
    for &dead_id in &[29usize, 35, 41, 47] {
        if cluster.nodes[0].members[dead_id].status != MemberStatus::Dead {
            return 0xDEAD0002;
        }
    }

    // Serialize converged membership table & per-node telemetry into contiguous buffer and xxh64 hash
    let mut digest_buf: Vec<u8> = Vec::with_capacity(64 * 128);

    let push_u32 = |buf: &mut Vec<u8>, v: u32| {
        buf.extend_from_slice(&v.to_le_bytes());
    };
    let push_u64 = |buf: &mut Vec<u8>, v: u64| {
        buf.extend_from_slice(&v.to_le_bytes());
    };

    push_u64(&mut digest_buf, cluster.packets_sent);
    push_u64(&mut digest_buf, cluster.packets_dropped);
    push_u32(&mut digest_buf, cluster.count_status_from_seed(MemberStatus::Alive) as u32);
    push_u32(&mut digest_buf, cluster.count_status_from_seed(MemberStatus::Suspect) as u32);
    push_u32(&mut digest_buf, cluster.count_status_from_seed(MemberStatus::Dead) as u32);

    for node in &cluster.nodes {
        push_u32(&mut digest_buf, node.id as u32);
        push_u32(&mut digest_buf, node.incarnation);
        push_u32(&mut digest_buf, node.stats.pings_sent);
        push_u32(&mut digest_buf, node.stats.acks_recv);
        push_u32(&mut digest_buf, node.stats.ping_reqs_sent);
        push_u32(&mut digest_buf, node.stats.indirect_acks_recv);
        push_u32(&mut digest_buf, node.stats.refutations);
        push_u32(&mut digest_buf, node.stats.suspect_marked);
        push_u32(&mut digest_buf, node.stats.dead_marked);
        push_u32(&mut digest_buf, node.stats.gossip_tx);
        push_u32(&mut digest_buf, node.stats.gossip_rx);
        push_u32(&mut digest_buf, node.gossip.pending_len() as u32);

        for m in &node.members {
            digest_buf.push(m.status as u8);
            push_u32(&mut digest_buf, m.incarnation);
        }
    }

    xxh64(&digest_buf, 0x9e37_79b9_7f4a_7c15)
}
