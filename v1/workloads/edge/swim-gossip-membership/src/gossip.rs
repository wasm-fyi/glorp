use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::protocol::{GossipUpdate, MemberEntry, MemberStatus, MAX_PIGGYBACK};

#[derive(Clone, Debug)]
struct DisseminationItem {
    update: GossipUpdate,
    tx_count: u16,
}

/// Bounded-retransmission SWIM piggyback dissemination buffer.
/// Prioritizes updates with the fewest transmissions so newly discovered
/// state transitions propagate rapidly across the cluster.
#[derive(Clone, Debug)]
pub struct GossipBuffer {
    items: Vec<DisseminationItem>,
    max_transmits: u16,
}

impl GossipBuffer {
    pub fn new(cluster_size: usize) -> Self {
        let log2_n = (usize::BITS - cluster_size.max(2).leading_zeros()) as u16;
        let max_tx = (3 * log2_n).max(6);
        Self {
            items: Vec::with_capacity(64),
            max_transmits: max_tx,
        }
    }

    pub fn push_update(&mut self, upd: GossipUpdate) {
        if let Some(pos) = self.items.iter().position(|it| it.update.subject == upd.subject) {
            let cur = &mut self.items[pos];
            if supersedes(&upd, cur.update.incarnation, cur.update.status) {
                cur.update = upd;
                cur.tx_count = 0;
            }
            return;
        }
        self.items.push(DisseminationItem {
            update: upd,
            tx_count: 0,
        });
    }

    /// Select up to `MAX_PIGGYBACK` updates with the lowest `tx_count`,
    /// incrementing their transmit counts and retiring any that reach `max_transmits`.
    pub fn pop_piggyback(&mut self) -> SmallVec<[GossipUpdate; MAX_PIGGYBACK]> {
        let mut out: SmallVec<[GossipUpdate; MAX_PIGGYBACK]> = SmallVec::new();
        if self.items.is_empty() {
            return out;
        }

        // Sort ascending by (tx_count, status DESC so Dead/Suspect propagate fast, subject)
        self.items.sort_unstable_by(|a, b| {
            a.tx_count
                .cmp(&b.tx_count)
                .then_with(|| (b.update.status as u8).cmp(&(a.update.status as u8)))
                .then_with(|| a.update.subject.cmp(&b.update.subject))
        });

        let take = self.items.len().min(MAX_PIGGYBACK);
        for item in self.items.iter_mut().take(take) {
            out.push(item.update);
            item.tx_count += 1;
        }

        self.items.retain(|it| it.tx_count < self.max_transmits);
        out
    }

    pub fn pending_len(&self) -> usize {
        self.items.len()
    }
}

/// SWIM update dominance rule:
/// - Higher incarnation always supersedes lower incarnation.
/// - At equal incarnation: Dead > Suspect > Alive (strictly greater status wins).
#[inline]
pub fn supersedes(incoming: &GossipUpdate, cur_incarnation: u32, cur_status: MemberStatus) -> bool {
    if incoming.incarnation > cur_incarnation {
        return true;
    }
    if incoming.incarnation == cur_incarnation {
        return (incoming.status as u8) > (cur_status as u8);
    }
    false
}

/// Apply an incoming gossip update to a member entry.
/// Returns `Some(true)` if entry state changed, `Some(false)` if ignored,
/// or `None` if `subject == self_id` and self must refute.
pub fn apply_member_update(
    entry: &mut MemberEntry,
    upd: &GossipUpdate,
    now_tick: u64,
    is_self: bool,
) -> Option<bool> {
    if is_self {
        if upd.status != MemberStatus::Alive && upd.incarnation >= entry.incarnation {
            return None; // Caller must refute by bumping incarnation
        }
        return Some(false);
    }

    if supersedes(upd, entry.incarnation, entry.status) {
        entry.incarnation = upd.incarnation;
        entry.status = upd.status;
        entry.flags = upd.flags;
        entry.last_change_tick = now_tick;
        return Some(true);
    }
    Some(false)
}
