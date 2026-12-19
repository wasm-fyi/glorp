///|
/// JetStream 64-bit sliding sequence bitmap, Nats-Msg-Id deduplication window,
/// and consumer Ack/Nak state tracker.

pub enum PublishStatus {
  Accepted(UInt64)
  DuplicateMsgId(UInt64)
  DuplicateSeq(UInt64)
  InvalidSubject
}

///|
pub struct SequenceBitmap64 {
  mut base_seq : UInt64
  mut seen_mask : UInt64
  mut acked_mask : UInt64
  mut highest_seq : UInt64
  mut total_accepted : Int
  mut dup_seq_count : Int
  mut ooo_count : Int
}

///|
pub fn SequenceBitmap64::new() -> SequenceBitmap64 {
  {
    base_seq: 1UL,
    seen_mask: 0UL,
    acked_mask: 0UL,
    highest_seq: 0UL,
    total_accepted: 0,
    dup_seq_count: 0,
    ooo_count: 0,
  }
}

///|
fn SequenceBitmap64::advance_window(self : SequenceBitmap64) -> Unit {
  // Advance base_seq while LSB of both seen_mask and acked_mask are 1
  while (self.seen_mask & 1UL) != 0UL && (self.acked_mask & 1UL) != 0UL {
    self.seen_mask = self.seen_mask >> 1
    self.acked_mask = self.acked_mask >> 1
    self.base_seq = self.base_seq + 1UL
  }
}

///|
pub fn SequenceBitmap64::record_seq(self : SequenceBitmap64, seq : UInt64) -> Bool {
  if seq < self.base_seq {
    self.dup_seq_count = self.dup_seq_count + 1
    return false
  }
  let mut delta = (seq - self.base_seq).to_int()
  if delta >= 64 {
    // Slide window forward forcibly if gap exceeds 64
    let shift = delta - 63
    if shift >= 64 {
      self.seen_mask = 0UL
      self.acked_mask = 0UL
    } else {
      self.seen_mask = self.seen_mask >> shift
      self.acked_mask = self.acked_mask >> shift
    }
    self.base_seq = self.base_seq + shift.to_uint64()
    delta = (seq - self.base_seq).to_int()
  }
  let bit = 1UL << delta
  if (self.seen_mask & bit) != 0UL {
    self.dup_seq_count = self.dup_seq_count + 1
    return false
  }
  self.seen_mask = self.seen_mask | bit
  if seq <= self.highest_seq {
    self.ooo_count = self.ooo_count + 1
  } else {
    self.highest_seq = seq
  }
  self.total_accepted = self.total_accepted + 1
  true
}

///|
pub fn SequenceBitmap64::ack_seq(self : SequenceBitmap64, seq : UInt64) -> Bool {
  if seq < self.base_seq {
    return false
  }
  let delta = (seq - self.base_seq).to_int()
  if delta >= 64 {
    return false
  }
  let bit = 1UL << delta
  if (self.seen_mask & bit) == 0UL || (self.acked_mask & bit) != 0UL {
    return false
  }
  self.acked_mask = self.acked_mask | bit
  self.advance_window()
  true
}

///|
pub struct PendingDelivery {
  seq : UInt64
  subject : String
  deliveries : Int
  next_attempt_tick : Int
}

///|
pub struct JetStreamBroker {
  trie : SubjectTrie
  seq_win : SequenceBitmap64
  dedup_map : @hashmap.HashMap[String, (UInt64, Int)]
  dedup_ring : @deque.Deque[(String, Int)]
  dedup_window_ticks : Int
  pending : @hashmap.HashMap[UInt64, PendingDelivery]
  redelivery_q : @deque.Deque[UInt64]
  mut total_routed : Int
  mut total_acks : Int
  mut total_naks : Int
  mut total_dedup_hits : Int
  mut next_seq : UInt64
}

///|
pub fn JetStreamBroker::new(dedup_window_ticks : Int) -> JetStreamBroker {
  {
    trie: SubjectTrie::new(),
    seq_win: SequenceBitmap64::new(),
    dedup_map: @hashmap.HashMap([], capacity=256),
    dedup_ring: @deque.Deque([], capacity=256),
    dedup_window_ticks,
    pending: @hashmap.HashMap([], capacity=128),
    redelivery_q: @deque.Deque([], capacity=64),
    total_routed: 0,
    total_acks: 0,
    total_naks: 0,
    total_dedup_hits: 0,
    next_seq: 1UL,
  }
}

///|
fn JetStreamBroker::evict_expired_msg_ids(
  self : JetStreamBroker,
  tick : Int,
) -> Unit {
  while !self.dedup_ring.is_empty() {
    match self.dedup_ring.front() {
      Some((mid, exp_tick)) =>
        if exp_tick <= tick {
          ignore(self.dedup_ring.pop_front())
          match self.dedup_map.get(mid) {
            Some((_, cur_exp)) =>
              if cur_exp <= tick {
                self.dedup_map.remove(mid)
              }
            None => ()
          }
        } else {
          break
        }
      None => break
    }
  }
}

///|
pub fn JetStreamBroker::publish(
  self : JetStreamBroker,
  subject : String,
  msg_id : String?,
  explicit_seq : UInt64?,
  tick : Int,
) -> PublishStatus {
  self.evict_expired_msg_ids(tick)
  match msg_id {
    Some(mid) =>
      match self.dedup_map.get(mid) {
        Some((orig_seq, _)) => {
          self.total_dedup_hits = self.total_dedup_hits + 1
          return DuplicateMsgId(orig_seq)
        }
        None => ()
      }
    None => ()
  }
  let seq = match explicit_seq {
    Some(s) => s
    None => {
      let s = self.next_seq
      self.next_seq = s + 1UL
      s
    }
  }
  if explicit_seq is Some(s) && s >= self.next_seq {
    self.next_seq = s + 1UL
  }
  if !self.seq_win.record_seq(seq) {
    return DuplicateSeq(seq)
  }
  match msg_id {
    Some(mid) => {
      let exp = tick + self.dedup_window_ticks
      self.dedup_map.set(mid, (seq, exp))
      self.dedup_ring.push_back((mid, exp))
    }
    None => ()
  }
  let subs = self.trie.match_subject(subject)
  if subs.length() == 0 && split_subject_tokens(subject) is None {
    return InvalidSubject
  }
  self.total_routed = self.total_routed + subs.length()
  if subs.length() > 0 {
    self.pending.set(seq, {
      seq,
      subject,
      deliveries: 1,
      next_attempt_tick: tick + 5,
    })
  } else {
    ignore(self.seq_win.ack_seq(seq))
  }
  Accepted(seq)
}

///|
pub fn JetStreamBroker::ack(self : JetStreamBroker, seq : UInt64) -> Bool {
  if self.pending.contains(seq) {
    self.pending.remove(seq)
    ignore(self.seq_win.ack_seq(seq))
    self.total_acks = self.total_acks + 1
    true
  } else {
    false
  }
}

///|
pub fn JetStreamBroker::nak(
  self : JetStreamBroker,
  seq : UInt64,
  tick : Int,
) -> Bool {
  match self.pending.get(seq) {
    Some(p) => {
      self.pending.set(seq, {
        seq: p.seq,
        subject: p.subject,
        deliveries: p.deliveries + 1,
        next_attempt_tick: tick + 2,
      })
      self.redelivery_q.push_back(seq)
      self.total_naks = self.total_naks + 1
      true
    }
    None => false
  }
}

///|
pub fn JetStreamBroker::process_redeliveries(
  self : JetStreamBroker,
  tick : Int,
) -> Int {
  let mut redelivered = 0
  let count = self.redelivery_q.length()
  for i = 0; i < count; i = i + 1 {
    match self.redelivery_q.pop_front() {
      Some(seq) =>
        match self.pending.get(seq) {
          Some(p) =>
            if p.next_attempt_tick <= tick {
              let subs = self.trie.match_subject(p.subject)
              self.total_routed = self.total_routed + subs.length()
              redelivered = redelivered + 1
              ignore(self.ack(seq))
            } else {
              self.redelivery_q.push_back(seq)
            }
          None => ()
        }
      None => break
    }
  }
  redelivered
}
