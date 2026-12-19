// ============================================================================
// Cap'n Proto RPC Protocol Types, Descriptors, and GC Object Graph Values
// ============================================================================

priv struct PointerOp {
  field_idx : Int
}

priv enum CapDescriptor {
  NoneCap
  SenderHosted(UInt)                 // export_id on sender
  SenderPromise(UInt)                // promise export_id on sender
  ReceiverHosted(UInt)               // import_id on receiver
  ReceiverAnswer(UInt, Array[PointerOp]) // pipelined answer on receiver
}

priv enum MessageTarget {
  ImportedCap(UInt)                  // export_id on receiver (import_id on sender)
  PromisedAnswer(UInt, Array[PointerOp]) // question/answer id + pointer transform
}

priv enum PayloadValue {
  PVNull
  PVInt(Int64)
  PVText(String)
  PVStruct(Array[PayloadValue], Array[CapDescriptor]) // (fields, cap_table)
  PVCapRef(Int) // index into cap_table
}

priv enum RpcResult {
  ResPayload(PayloadValue)
  ResException(Int, String)
  ResCanceled
}

priv enum ResolveOutcome {
  ResolveCap(CapDescriptor)
  ResolveExn(Int, String)
}

priv enum DisembargoKind {
  SenderLoopback(UInt)
  ReceiverLoopback(UInt)
}

priv enum RpcMessage {
  Bootstrap(UInt) // question_id
  Call(UInt, MessageTarget, UInt64, Int, PayloadValue) // q_id, target, iface, method, params
  Return(UInt, Bool, RpcResult) // answer_id, release_param_caps, result
  Finish(UInt, Bool) // question_id, release_result_caps
  Resolve(UInt, ResolveOutcome) // promise_export_id, outcome
  Release(UInt, Int) // export_id, ref_count
  Disembargo(MessageTarget, DisembargoKind)
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_payload(v : PayloadValue, h0 : UInt64) -> UInt64 {
  let mut h = h0
  match v {
    PVNull => mix64(h, 0x11UL)
    PVInt(x) => mix64(h, x.reinterpret_as_uint64())
    PVText(s) => {
      h = mix64(h, s.length().to_uint64())
      for i = 0; i < s.length(); i = i + 1 {
        h = mix64(h, s[i].to_uint64())
      }
      h
    }
    PVStruct(fields, caps) => {
      h = mix64(h, fields.length().to_uint64())
      for i = 0; i < fields.length(); i = i + 1 {
        h = hash_payload(fields[i], h)
      }
      h = mix64(h, caps.length().to_uint64())
      for i = 0; i < caps.length(); i = i + 1 {
        h = mix64(h, cap_desc_tag(caps[i]).to_uint64())
      }
      h
    }
    PVCapRef(idx) => mix64(h, (idx + 1000).to_uint64())
  }
}

fn cap_desc_tag(c : CapDescriptor) -> Int {
  match c {
    NoneCap => 0
    SenderHosted(_) => 1
    SenderPromise(_) => 2
    ReceiverHosted(_) => 3
    ReceiverAnswer(_, _) => 4
  }
}

/// Follow Cap'n Proto PromisedAnswer.transform pointer ops over a GC PayloadValue
fn extract_cap_from_payload(v : PayloadValue, ops : Array[PointerOp]) -> CapDescriptor {
  let mut cur = v
  let mut cap_table : Array[CapDescriptor] = []
  for i = 0; i < ops.length(); i = i + 1 {
    let fidx = ops[i].field_idx
    match cur {
      PVStruct(fields, caps) => {
        cap_table = caps
        if fidx >= 0 && fidx < fields.length() {
          cur = fields[fidx]
        } else {
          return NoneCap
        }
      }
      _ => return NoneCap
    }
  }
  match cur {
    PVCapRef(cidx) => {
      if cidx >= 0 && cidx < cap_table.length() {
        cap_table[cidx]
      } else {
        NoneCap
      }
    }
    PVStruct(_, caps) => {
      if caps.length() > 0 {
        caps[0]
      } else {
        NoneCap
      }
    }
    _ => NoneCap
  }
}
