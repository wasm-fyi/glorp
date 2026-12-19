// ============================================================================
// Cap'n Proto RPC Vat: Export/Import Tables, Question DAG & Embargo Queues
// ============================================================================

priv enum CapEndpoint {
  LocalObject(UInt64, Int)      // (interface_id, object_state_id)
  RemoteProxy(Int, UInt)        // (peer_vat_id, remote_import_id)
  PendingPromise(UInt)          // promise_id
  BrokenCap(Int)                // error_code
}

priv struct ExportEntry {
  export_id : UInt
  mut ref_count : Int
  is_promise : Bool
  mut endpoint : CapEndpoint
}

priv struct ImportEntry {
  import_id : UInt
  peer_vat : Int
  mut ref_count : Int
  is_promise : Bool
  mut embargoed : Bool
}

priv struct QuestionEntry {
  question_id : UInt
  peer_vat : Int
  mut completed : Bool
  mut finished : Bool
  mut result : RpcResult?
  mut pipelined_count : Int
}

priv struct DeferredPipelineCall {
  from_vat : Int
  question_id : UInt
  transform : Array[PointerOp]
  iface_id : UInt64
  method_id : Int
  params : PayloadValue
}

priv struct AnswerEntry {
  answer_id : UInt
  from_vat : Int
  mut resolved : Bool
  mut result : RpcResult?
  pending_pipelined : Array[DeferredPipelineCall]
}

priv struct OutboundFrame {
  from_vat : Int
  to_vat : Int
  msg : RpcMessage
}

priv struct Vat {
  vat_id : Int
  exports : @hashmap.HashMap[UInt, ExportEntry]
  imports : @hashmap.HashMap[UInt, ImportEntry]
  questions : @hashmap.HashMap[UInt, QuestionEntry]
  answers : @hashmap.HashMap[UInt, AnswerEntry]
  embargo_queues : @hashmap.HashMap[UInt, Array[DeferredPipelineCall]]
  buckets : @hashmap.HashMap[Int, @hashmap.HashMap[String, Int64]]
  mut next_export_id : UInt
  mut next_import_id : UInt
  mut next_question_id : UInt
  mut next_embargo_id : UInt
  mut next_state_id : Int
  mut bootstrap_export_id : UInt
  mut calls_handled : Int
  mut pipeline_resolutions : Int
  mut disembargo_count : Int
  mut releases_processed : Int
}

fn Vat::new(vat_id : Int) -> Vat {
  {
    vat_id,
    exports: HashMap([], capacity=64),
    imports: HashMap([], capacity=64),
    questions: HashMap([], capacity=64),
    answers: HashMap([], capacity=64),
    embargo_queues: HashMap([], capacity=16),
    buckets: HashMap([], capacity=16),
    next_export_id: 1U,
    next_import_id: 1U,
    next_question_id: 1U,
    next_embargo_id: 1U,
    next_state_id: 100,
    bootstrap_export_id: 0U,
    calls_handled: 0,
    pipeline_resolutions: 0,
    disembargo_count: 0,
    releases_processed: 0,
  }
}

fn Vat::alloc_export(self : Vat, ep : CapEndpoint, is_promise : Bool) -> UInt {
  let id = self.next_export_id
  self.next_export_id = self.next_export_id + 1U
  self.exports.set(id, {
    export_id: id,
    ref_count: 1,
    is_promise,
    endpoint: ep,
  })
  id
}

fn Vat::alloc_import(self : Vat, peer_vat : Int, remote_export_id : UInt, is_promise : Bool) -> UInt {
  let id = self.next_import_id
  self.next_import_id = self.next_import_id + 1U
  self.imports.set(id, {
    import_id: id,
    peer_vat,
    ref_count: 1,
    is_promise,
    embargoed: false,
  })
  id
}

fn Vat::alloc_state_id(self : Vat) -> Int {
  let s = self.next_state_id
  self.next_state_id = self.next_state_id + 1
  s
}

/// Typed function-reference capability method dispatcher
fn Vat::invoke_local(
  self : Vat,
  iface_id : UInt64,
  state_id : Int,
  method_id : Int,
  params : PayloadValue,
  dispatch_fn : (Vat, UInt64, Int, Int, PayloadValue) -> RpcResult
) -> RpcResult {
  self.calls_handled = self.calls_handled + 1
  dispatch_fn(self, iface_id, state_id, method_id, params)
}
