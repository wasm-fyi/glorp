// ============================================================================
// Multi-Replica Collaborative Session, Out-of-Order Sync & Convergence Check
// ============================================================================

priv struct Replica {
  actor : Int
  dag : CausalDag
  doc : DocState
  mut local_ctr : Int
}

fn Replica::new(actor : Int) -> Replica {
  { actor, dag: CausalDag::new(), doc: DocState::new(), local_ctr: 0 }
}

fn Replica::next_id(self : Replica) -> OpId {
  let c = if self.dag.max_ctr > self.local_ctr {
    self.dag.max_ctr + 1
  } else {
    self.local_ctr + 1
  }
  self.local_ctr = c
  { ctr: c, actor: self.actor }
}

fn Replica::clone_heads(self : Replica) -> Array[OpId] {
  let out : Array[OpId] = []
  for i = 0; i < self.dag.heads.length(); i = i + 1 {
    out.push(self.dag.heads[i])
  }
  out
}

fn Replica::emit_local(self : Replica, kind : OpKind) -> CrdtOp {
  let op : CrdtOp = { id: self.next_id(), deps: self.clone_heads(), kind }
  let ready = self.dag.enqueue_and_drain(op)
  for i = 0; i < ready.length(); i = i + 1 {
    self.doc.apply_op(ready[i])
  }
  op
}

fn Replica::receive_remote(self : Replica, op : CrdtOp) -> Int {
  let ready = self.dag.enqueue_and_drain(op)
  for i = 0; i < ready.length(); i = i + 1 {
    self.doc.apply_op(ready[i])
  }
  ready.length()
}

fn Replica::insert_text_str(
  self : Replica,
  text_obj : ObjId,
  after_pos : Int,
  s : String,
  out_ops : Array[CrdtOp],
) -> Unit {
  let seq = self.doc.ensure_seq(text_obj)
  let mut after_id : OpId? = if after_pos < 0 {
    None
  } else {
    seq.nth_visible_id(after_pos)
  }
  for i = 0; i < s.length(); i = i + 1 {
    let op = self.emit_local(RgaInsert(text_obj, after_id, VChar(s[i].to_int())))
    out_ops.push(op)
    after_id = Some(op.id)
  }
}

fn run_crdt_workload() -> UInt64 {
  let r0 = Replica::new(0)
  let r1 = Replica::new(1)
  let r2 = Replica::new(2)
  let r3 = Replica::new(3)
  let replicas = [r0, r1, r2, r3]

  let all_ops : Array[CrdtOp] = []

  // Round 1: Replica 0 initializes nested document schema:
  // { title: Text("Design"), body: Text(""), tags: List[], meta: Map{ rev: 1, stars: Counter } }
  let op_title = r0.emit_local(MakeText(Root, "title"))
  let op_body = r0.emit_local(MakeText(Root, "body"))
  let op_tags = r0.emit_local(MakeList(Root, "tags"))
  let op_meta = r0.emit_local(MakeMap(Root, "meta"))
  let title_id = Obj(op_title.id)
  let body_id = Obj(op_body.id)
  let tags_id = Obj(op_tags.id)
  let meta_id = Obj(op_meta.id)

  all_ops.push(op_title)
  all_ops.push(op_body)
  all_ops.push(op_tags)
  all_ops.push(op_meta)

  all_ops.push(r0.emit_local(MapPut(meta_id, "rev", VInt(1L))))
  all_ops.push(r0.emit_local(MapPut(meta_id, "status", VStr("draft"))))
  all_ops.push(r0.emit_local(CounterInc(meta_id, "stars", 5L)))
  r0.insert_text_str(title_id, -1, "Design", all_ops)
  r0.insert_text_str(body_id, -1, "Initial spec for CRDT.", all_ops)

  // Broadcast schema + initial text to r1, r2, r3
  for i = 0; i < all_ops.length(); i = i + 1 {
    for a = 1; a < 4; a = a + 1 {
      ignore(replicas[a].receive_remote(all_ops[i]))
    }
  }

  // Round 2: Concurrent offline edits across all 4 replicas at overlapping offsets!
  let round2_ops : Array[CrdtOp] = []
  // r0 appends " v2" to title & updates meta.status
  r0.insert_text_str(title_id, 5, " v2", round2_ops)
  round2_ops.push(r0.emit_local(MapPut(meta_id, "status", VStr("review"))))
  round2_ops.push(r0.emit_local(CounterInc(meta_id, "stars", 3L)))

  // r1 concurrently inserts "RFC: " at head of title, edits body, adds tag
  r1.insert_text_str(title_id, -1, "RFC: ", round2_ops)
  r1.insert_text_str(body_id, 11, " multi-actor", round2_ops)
  round2_ops.push(r1.emit_local(RgaInsert(tags_id, None, VStr("wasm-gc"))))
  round2_ops.push(r1.emit_local(MapPut(meta_id, "status", VStr("active"))))
  round2_ops.push(r1.emit_local(CounterInc(meta_id, "stars", 7L)))

  // r2 concurrently inserts " [WIP]" at end of title, deletes word in body, adds tag & nested Map
  r2.insert_text_str(title_id, 5, " [WIP]", round2_ops)
  let body_vis = r2.doc.ensure_seq(body_id).visible_ids()
  for k = 0; k < 4; k = k + 1 {
    round2_ops.push(r2.emit_local(RgaDelete(body_id, body_vis[k])))
  }
  round2_ops.push(r2.emit_local(RgaInsert(tags_id, None, VStr("crdt"))))
  let op_acl = r2.emit_local(MakeMap(meta_id, "acl"))
  round2_ops.push(op_acl)
  round2_ops.push(r2.emit_local(MapPut(Obj(op_acl.id), "owner", VStr("alice"))))

  // r3 concurrently inserts into body, deletes a map key, increments counter, appends 60 chars
  r3.insert_text_str(body_id, 7, " (verified)", round2_ops)
  round2_ops.push(r3.emit_local(MapPut(meta_id, "rev", VInt(2L))))
  round2_ops.push(r3.emit_local(MapPut(meta_id, "temp", VBool(true))))
  round2_ops.push(r3.emit_local(MapPut(meta_id, "nullable", VNull)))
  round2_ops.push(r3.emit_local(MapDel(meta_id, "temp")))
  round2_ops.push(r3.emit_local(CounterInc(meta_id, "stars", 11L)))
  r3.insert_text_str(body_id, 15, " Concurrent RGA edits merge deterministically!", round2_ops)

  // Deliver Round 2 ops in 4 DIFFERENT orders (forward, reversed/out-of-order, strided, and with duplicates!)
  let n2 = round2_ops.length()
  // Replica 0: reversed order (triggers heavy causal buffering in CausalDag!)
  for i = n2 - 1; i >= 0; i = i - 1 {
    ignore(r0.receive_remote(round2_ops[i]))
  }
  // Replica 1: odd indices then even indices
  for i = 1; i < n2; i = i + 2 {
    ignore(r1.receive_remote(round2_ops[i]))
  }
  for i = 0; i < n2; i = i + 2 {
    ignore(r1.receive_remote(round2_ops[i]))
  }
  // Replica 2: forward + duplicate delivery
  for i = 0; i < n2; i = i + 1 {
    ignore(r2.receive_remote(round2_ops[i]))
  }
  for i = 0; i < n2; i = i + 3 {
    ignore(r2.receive_remote(round2_ops[i]))
  }
  // Replica 3: rotated blocks
  for i = n2 / 2; i < n2; i = i + 1 {
    ignore(r3.receive_remote(round2_ops[i]))
  }
  for i = 0; i < n2 / 2; i = i + 1 {
    ignore(r3.receive_remote(round2_ops[i]))
  }

  // Round 3: Concurrent deletes + nested edits after sync, again delivered out-of-order
  let round3_ops : Array[CrdtOp] = []
  let title_vis0 = r0.doc.ensure_seq(title_id).visible_ids()
  for k = 0; k < title_vis0.length(); k = k + 5 {
    round3_ops.push(r0.emit_local(RgaDelete(title_id, title_vis0[k])))
  }
  let title_vis1 = r1.doc.ensure_seq(title_id).visible_ids()
  if title_vis1.length() > 3 {
    round3_ops.push(r1.emit_local(RgaDelete(title_id, title_vis1[2])))
    round3_ops.push(r1.emit_local(RgaInsert(title_id, Some(title_vis1[2]), VChar('!'))))
  }
  round3_ops.push(r2.emit_local(MapPut(Obj(op_acl.id), "mode", VStr("rw"))))
  round3_ops.push(r3.emit_local(CounterInc(meta_id, "stars", 16L)))

  let n3 = round3_ops.length()
  for i = n3 - 1; i >= 0; i = i - 1 {
    ignore(r0.receive_remote(round3_ops[i]))
    ignore(r3.receive_remote(round3_ops[i]))
  }
  for i = 0; i < n3; i = i + 1 {
    ignore(r1.receive_remote(round3_ops[i]))
    ignore(r2.receive_remote(round3_ops[i]))
  }

  // Verify zero un-drained pending ops and EXACT Strong Eventual Consistency across all 4 replicas!
  let h0 = r0.doc.canonical_hash()
  let h1 = r1.doc.canonical_hash()
  let h2 = r2.doc.canonical_hash()
  let h3 = r3.doc.canonical_hash()

  for a = 0; a < 4; a = a + 1 {
    if replicas[a].dag.pending.length() != 0 {
      return 0xDEAD0001UL | a.to_uint64()
    }
  }
  if h0 != h1 || h0 != h2 || h0 != h3 {
    return 0xDEAD0002UL
  }
  if r0.dag.buffered_out_of_order == 0 || r2.dag.duplicates_ignored == 0 {
    return 0xDEAD0003UL
  }

  let title_seq = r0.doc.ensure_seq(title_id)
  let body_seq = r0.doc.ensure_seq(body_id)
  let tags_seq = r0.doc.ensure_seq(tags_id)

  let mut out = h0
  out = fnv_mix(out, title_seq.visible_len().to_uint64())
  out = fnv_mix(out, body_seq.visible_len().to_uint64())
  out = fnv_mix(out, tags_seq.visible_len().to_uint64())
  out = fnv_mix(out, title_seq.tombstones.to_uint64())
  out = fnv_mix(out, body_seq.tombstones.to_uint64())
  out = fnv_mix(out, r0.dag.ops.length().to_uint64())
  out = fnv_mix(out, r0.dag.buffered_out_of_order.to_uint64())
  out = fnv_mix(out, r2.dag.duplicates_ignored.to_uint64())
  out
}
