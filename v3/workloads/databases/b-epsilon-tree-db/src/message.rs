//! Bε-Tree buffered message types and algebraic composition.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MsgOp {
    Put(i64),
    UpsertAdd(i64),
    Delete,
}

#[derive(Clone, Copy, Debug)]
pub struct Message {
    pub key: u64,
    pub seq: u64,
    pub op: MsgOp,
}

/// Compose an `older` operation with a `newer` operation for the same key.
#[inline]
pub fn compose_op(older: MsgOp, newer: MsgOp) -> MsgOp {
    match (older, newer) {
        (_, MsgOp::Put(v)) => MsgOp::Put(v),
        (_, MsgOp::Delete) => MsgOp::Delete,
        (MsgOp::Put(v), MsgOp::UpsertAdd(d)) => MsgOp::Put(v.wrapping_add(d)),
        (MsgOp::Delete, MsgOp::UpsertAdd(d)) => MsgOp::Put(d),
        (MsgOp::UpsertAdd(a), MsgOp::UpsertAdd(b)) => MsgOp::UpsertAdd(a.wrapping_add(b)),
    }
}

/// Apply a message to a materialized leaf state (`Option<i64>`).
#[inline]
pub fn apply_to_base(base: Option<i64>, op: MsgOp) -> Option<i64> {
    match (base, op) {
        (_, MsgOp::Put(v)) => Some(v),
        (_, MsgOp::Delete) => None,
        (Some(v), MsgOp::UpsertAdd(d)) => Some(v.wrapping_add(d)),
        (None, MsgOp::UpsertAdd(d)) => Some(d),
    }
}

/// Sort a message batch by `(key, seq)` and compact consecutive messages for identical keys.
pub fn sort_and_compact_batch(batch: &mut Vec<Message>) {
    if batch.len() <= 1 {
        return;
    }
    batch.sort_unstable_by(|a, b| a.key.cmp(&b.key).then_with(|| a.seq.cmp(&b.seq)));
    let mut write = 0usize;
    for i in 1..batch.len() {
        if batch[i].key == batch[write].key {
            batch[write].op = compose_op(batch[write].op, batch[i].op);
            batch[write].seq = batch[i].seq;
        } else {
            write += 1;
            batch[write] = batch[i];
        }
    }
    batch.truncate(write + 1);
}
