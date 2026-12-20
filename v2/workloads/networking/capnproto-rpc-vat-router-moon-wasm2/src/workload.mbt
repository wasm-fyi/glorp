// ============================================================================
// Cap'n Proto Service Object Implementations & Pipelined RPC Workload
// ============================================================================

const IFACE_GATEWAY : UInt64 = 0x1000UL
const IFACE_SESSION : UInt64 = 0x2000UL
const IFACE_BUCKET  : UInt64 = 0x3000UL
const IFACE_COMPUTE : UInt64 = 0x4000UL

fn rpc_service_dispatch(
  vat : Vat,
  iface_id : UInt64,
  state_id : Int,
  method_id : Int,
  params : PayloadValue
) -> RpcResult {
  if iface_id == IFACE_GATEWAY {
    if method_id == 0 {
      // login(user_id) -> { session: Cap(Session), token: Int64 }
      let sess_state = vat.alloc_state_id()
      let sess_exp = vat.alloc_export(LocalObject(IFACE_SESSION, sess_state), false)
      let uid = match params {
        PVInt(x) => x
        _ => 1L
      }
      ResPayload(PVStruct([PVCapRef(0), PVInt(uid * 31L + 7L)], [SenderHosted(sess_exp)]))
    } else {
      // getCompute() -> { compute: Cap(Compute) }
      let comp_state = vat.alloc_state_id()
      let comp_exp = vat.alloc_export(LocalObject(IFACE_COMPUTE, comp_state), false)
      ResPayload(PVStruct([PVCapRef(0)], [SenderHosted(comp_exp)]))
    }
  } else if iface_id == IFACE_SESSION {
    // openBucket(bucket_id) -> { bucket: Cap(KVBucket) }
    let bid = match params {
      PVInt(x) => x.to_int()
      _ => state_id
    }
    if !vat.buckets.contains(bid) {
      vat.buckets.set(bid, HashMap([], capacity=16))
    }
    let b_exp = vat.alloc_export(LocalObject(IFACE_BUCKET, bid), false)
    ResPayload(PVStruct([PVCapRef(0), PVInt(bid.to_int64())], [SenderHosted(b_exp)]))
  } else if iface_id == IFACE_BUCKET {
    let map = match vat.buckets.get(state_id) {
      Some(m) => m
      None => {
        let m : @hashmap.HashMap[String, Int64] = HashMap([], capacity=16)
        vat.buckets.set(state_id, m)
        m
      }
    }
    if method_id == 0 {
      // put(key, val)
      match params {
        PVStruct(fields, _) => {
          let k = match fields[0] {
            PVText(s) => s
            _ => "default"
          }
          let v = match fields[1] {
            PVInt(n) => n
            _ => 0L
          }
          map.set(k, v)
          ResPayload(PVInt(v + map.length().to_int64()))
        }
        _ => ResException(400, "bad put args")
      }
    } else if method_id == 1 {
      // get(key)
      let k = match params {
        PVText(s) => s
        _ => "default"
      }
      match map.get(k) {
        Some(v) => ResPayload(PVInt(v))
        None => ResPayload(PVNull)
      }
    } else {
      // deriveView(offset) -> new KVBucket export sharing state_id
      let view_exp = vat.alloc_export(LocalObject(IFACE_BUCKET, state_id), false)
      ResPayload(PVStruct([PVCapRef(0)], [SenderHosted(view_exp)]))
    }
  } else if iface_id == IFACE_COMPUTE {
    let seed = match params {
      PVInt(x) => x.reinterpret_as_uint64()
      _ => 1UL
    }
    let mut acc = seed
    for r = 0; r < 16; r = r + 1 {
      acc = mix64(acc, (r + state_id).to_uint64())
    }
    ResPayload(PVInt(acc.reinterpret_as_int64()))
  } else {
    ResException(404, "unknown interface")
  }
}

fn run_capnp_rpc_router() -> UInt64 {
  // 4 Vats: 0=Client, 1=EdgeProxy, 2=AuthService, 3=StorageBackend
  let router = VatRouter::new(4)

  // Setup bootstrap objects on Vats 1, 2, 3
  let v2 = router.vats[2]
  v2.bootstrap_export_id = v2.alloc_export(LocalObject(IFACE_GATEWAY, 200), false)

  let v3 = router.vats[3]
  v3.bootstrap_export_id = v3.alloc_export(LocalObject(IFACE_SESSION, 300), false)

  // Vat 1 (EdgeProxy) holds an import from Vat 2 and exports a RemoteProxy bootstrap
  let v1 = router.vats[1]
  let imp_v2 = v1.alloc_import(2, v2.bootstrap_export_id, false)
  v1.bootstrap_export_id = v1.alloc_export(RemoteProxy(2, imp_v2), false)

  let mut h = 0xCBF29CE484222325UL

  // Run 40 multi-stage promise-pipelining sessions across Vats
  for round = 0; round < 40; round = round + 1 {
    // Stage A: Bootstrap Vat 2 directly + pipeline 4-hop chain BEFORE Bootstrap returns!
    // q_boot -> q_login (bootstrap.login) -> q_bucket (q_login[0].openBucket)
    // -> q_put (q_bucket[0].put) -> q_get (q_bucket[0].get) -> q_view (q_bucket[0].deriveView)
    let q_boot = router.send_bootstrap(0, 2)
    let q_login = router.send_call(
      0,
      2,
      PromisedAnswer(q_boot, [{ field_idx: 0 }]),
      IFACE_GATEWAY,
      0,
      PVInt((round + 1).to_int64()),
    )
    let q_bucket = router.send_call(
      0,
      2,
      PromisedAnswer(q_login, [{ field_idx: 0 }]),
      IFACE_SESSION,
      0,
      PVInt((round % 5).to_int64()),
    )
    let key_str = "k_" + (round % 7).to_string()
    let q_put = router.send_call(
      0,
      2,
      PromisedAnswer(q_bucket, [{ field_idx: 0 }]),
      IFACE_BUCKET,
      0,
      PVStruct([PVText(key_str), PVInt((round * 1337 + 42).to_int64())], []),
    )
    let q_get = router.send_call(
      0,
      2,
      PromisedAnswer(q_bucket, [{ field_idx: 0 }]),
      IFACE_BUCKET,
      1,
      PVText(key_str),
    )
    let q_view = router.send_call(
      0,
      2,
      PromisedAnswer(q_bucket, [{ field_idx: 0 }]),
      IFACE_BUCKET,
      2,
      PVNull,
    )
    let q_view_get = router.send_call(
      0,
      2,
      PromisedAnswer(q_view, [{ field_idx: 0 }]),
      IFACE_BUCKET,
      1,
      PVText(key_str),
    )

    // Stage B: Level-1 proxied call through EdgeProxy Vat 1 -> Auth Vat 2
    let q_proxy_boot = router.send_bootstrap(0, 1)
    let q_proxy_comp = router.send_call(
      0,
      1,
      PromisedAnswer(q_proxy_boot, [{ field_idx: 0 }]),
      IFACE_GATEWAY,
      1,
      PVNull,
    )

    // Stage C: Exercise SenderPromise -> Resolve -> Disembargo(SenderLoopback/ReceiverLoopback)
    let prom_id = v2.alloc_export(PendingPromise(900U + round.reinterpret_as_uint()), true)
    let q_prom_call = router.send_call(
      0,
      2,
      ImportedCap(prom_id),
      IFACE_COMPUTE,
      0,
      PVInt((round * 97).to_int64()),
    )
    let target_comp = v2.alloc_export(LocalObject(IFACE_COMPUTE, 77), false)
    router.send(0, 2, Resolve(prom_id, ResolveCap(SenderHosted(target_comp))))
    let emb_id = router.vats[0].next_embargo_id
    router.vats[0].next_embargo_id = emb_id + 1U
    router.send(0, 2, Disembargo(ImportedCap(target_comp), SenderLoopback(emb_id)))

    // Drain all messages across Vat queues
    router.drain(rpc_service_dispatch)

    // Collect & hash results from all Questions, then send Finish + Release
    let qs = [q_boot, q_login, q_bucket, q_put, q_get, q_view, q_view_get, q_proxy_boot, q_proxy_comp, q_prom_call]
    for qi = 0; qi < qs.length(); qi = qi + 1 {
      let qid = qs[qi]
      match router.vats[0].questions.get(qid) {
        Some(q) => {
          match q.result {
            Some(ResPayload(pv)) => h = hash_payload(pv, h)
            Some(ResException(code, _)) => h = mix64(h, code.to_uint64())
            Some(ResCanceled) => h = mix64(h, 0xCAFEUL)
            None => ()
          }
          router.send(0, q.peer_vat, Finish(qid, true))
        }
        None => ()
      }
    }
    router.send(0, 2, Release(prom_id, 1))
    router.send(0, 2, Release(target_comp, 1))
    router.drain(rpc_service_dispatch)
  }

  h = mix64(h, router.total_messages.to_uint64())
  h = mix64(h, router.pipelined_calls.to_uint64())
  h = mix64(h, router.proxy_forwards.to_uint64())
  h = mix64(h, router.resolved_promises.to_uint64())
  for vi = 0; vi < router.vats.length(); vi = vi + 1 {
    let vt = router.vats[vi]
    h = mix64(h, vt.calls_handled.to_uint64())
    h = mix64(h, vt.pipeline_resolutions.to_uint64())
    h = mix64(h, vt.disembargo_count.to_uint64())
    h = mix64(h, vt.releases_processed.to_uint64())
  }
  h
}
