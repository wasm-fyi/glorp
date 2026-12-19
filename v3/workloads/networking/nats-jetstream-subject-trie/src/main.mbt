///|
/// NATS Wildcard Subject Trie & JetStream Deduplication Benchmark

fn register_cluster_subs(trie : SubjectTrie, epoch : Int) -> Array[(Int, String)] {
  let created : Array[(Int, String)] = []
  let regions = ["us-east", "us-west", "eu-central", "ap-south"]
  let services = ["orders", "payments", "inventory", "shipping", "telemetry"]
  let actions = ["created", "updated", "cancelled", "settled", "failed"]
  let mut sid = 1

  // Exact + single-token wildcard `*` + multi-token `>` subscriptions
  for r = 0; r < regions.length(); r = r + 1 {
    let reg = regions[r]
    let s1 = "prod." + reg + ".orders.*"
    ignore(trie.subscribe(sid, s1, Some("order-workers")))
    created.push((sid, s1))
    sid = sid + 1

    let s2 = "prod." + reg + ".telemetry.>"
    ignore(trie.subscribe(sid, s2, None))
    created.push((sid, s2))
    sid = sid + 1

    let s3 = "prod." + reg + ".payments.settled"
    ignore(trie.subscribe(sid, s3, Some("ledger-sink")))
    created.push((sid, s3))
    sid = sid + 1
  }

  for sv = 0; sv < services.length(); sv = sv + 1 {
    let s4 = "prod.*." + services[sv] + ".>"
    ignore(trie.subscribe(sid, s4, Some("audit-pool")))
    created.push((sid, s4))
    sid = sid + 1
  }

  for ac = 0; ac < actions.length(); ac = ac + 1 {
    let s5 = "prod.*.*." + actions[ac]
    ignore(trie.subscribe(sid, s5, None))
    created.push((sid, s5))
    sid = sid + 1
  }

  ignore(trie.subscribe(sid, "$JS.API.STREAM.>", None))
  created.push((sid, "$JS.API.STREAM.>"))
  sid = sid + 1
  ignore(trie.subscribe(sid, "$JS.ACK.ORDERS.*.>", Some("js-ack-monitors")))
  created.push((sid, "$JS.ACK.ORDERS.*.>"))
  sid = sid + 1

  // Per-epoch dynamic wildcard subscriptions
  let dyn_s = "prod.*.dynamic." + (epoch % 3).to_string() + ".>"
  ignore(trie.subscribe(sid, dyn_s, None))
  created.push((sid, dyn_s))
  created
}

///|
fn run_broker_epoch(epoch : Int) -> UInt64 {
  let broker = JetStreamBroker::new(40)
  let subs = register_cluster_subs(broker.trie, epoch)

  let regions = ["us-east", "us-west", "eu-central", "ap-south"]
  let services = ["orders", "payments", "inventory", "shipping", "telemetry"]
  let actions = ["created", "updated", "cancelled", "settled", "failed"]

  let mut h = fnv1a_init()
  let pending_seqs : Array[UInt64] = []

  for tick = 0; tick < 360; tick = tick + 1 {
    let reg = regions[(tick + epoch) % regions.length()]
    let srv = services[(tick * 3 + epoch) % services.length()]
    let act = actions[(tick * 7 + epoch) % actions.length()]

    let subj = if tick % 11 == 0 {
      "prod." + reg + ".telemetry.cpu.core" + (tick % 8).to_string()
    } else if tick % 17 == 0 {
      "$JS.API.STREAM.INFO.ORDERS"
    } else if tick % 19 == 0 {
      "prod." + reg + ".dynamic." + (epoch % 3).to_string() + ".burst"
    } else {
      "prod." + reg + "." + srv + "." + act
    }

    // Periodic duplicate Nats-Msg-Id every 13th tick (within 40-tick dedup window)
    let msg_id = if tick % 13 == 0 && tick >= 13 {
      Some("msg-" + epoch.to_string() + "-" + (tick - 6).to_string())
    } else {
      Some("msg-" + epoch.to_string() + "-" + tick.to_string())
    }

    // Out-of-order explicit sequence injection every 23rd tick
    let exp_seq = if tick % 23 == 5 && tick > 10 {
      Some(broker.next_seq + 3UL)
    } else if tick % 23 == 8 && tick > 10 {
      Some(broker.next_seq - 2UL)
    } else {
      None
    }

    match broker.publish(subj, msg_id, exp_seq, tick) {
      Accepted(seq) => {
        h = fnv1a_u64(h, seq)
        pending_seqs.push(seq)
      }
      DuplicateMsgId(orig) => h = fnv1a_u64(h, orig ^ 0xA5A5UL)
      DuplicateSeq(dup) => h = fnv1a_u64(h, dup ^ 0x5A5AUL)
      InvalidSubject => h = fnv1a_int(h, -1)
    }

    // Consumer Ack / Nak pattern
    if pending_seqs.length() > 4 {
      let target = pending_seqs[0]
      ignore(pending_seqs.remove(0))
      if tick % 9 == 0 {
        ignore(broker.nak(target, tick))
      } else {
        ignore(broker.ack(target))
      }
    }

    ignore(broker.process_redeliveries(tick))

    // Unsubscribe and prune a few subscriptions mid-stream
    if tick == 180 && subs.length() > 4 {
      for k = 0; k < 3; k = k + 1 {
        let (dsid, dsubj) = subs[k]
        ignore(broker.trie.unsubscribe(dsid, dsubj))
      }
    }
  }

  // Drain remaining pending acks
  for i = 0; i < pending_seqs.length(); i = i + 1 {
    ignore(broker.ack(pending_seqs[i]))
  }
  ignore(broker.process_redeliveries(500))

  h = fnv1a_int(h, broker.trie.sub_count)
  h = fnv1a_int(h, broker.total_routed)
  h = fnv1a_int(h, broker.total_acks)
  h = fnv1a_int(h, broker.total_naks)
  h = fnv1a_int(h, broker.total_dedup_hits)
  h = fnv1a_int(h, broker.seq_win.total_accepted)
  h = fnv1a_int(h, broker.seq_win.dup_seq_count)
  h = fnv1a_int(h, broker.seq_win.ooo_count)
  h = fnv1a_u64(h, broker.seq_win.base_seq)
  h = fnv1a_u64(h, broker.seq_win.highest_seq)
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut acc = fnv1a_init()
  for epoch = 0; epoch < 5; epoch = epoch + 1 {
    acc = fnv1a_u64(acc, run_broker_epoch(epoch))
  }
  acc
}
