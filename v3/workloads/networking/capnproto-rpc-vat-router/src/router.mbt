// ============================================================================
// Cap'n Proto Level-1 Multi-Vat Promise-Pipelining Router
// ============================================================================

priv struct VatRouter {
  vats : Array[Vat]
  wire : @deque.Deque[OutboundFrame]
  mut total_messages : Int
  mut pipelined_calls : Int
  mut proxy_forwards : Int
  mut resolved_promises : Int
}

fn VatRouter::new(num_vats : Int) -> VatRouter {
  let vats : Array[Vat] = []
  for i = 0; i < num_vats; i = i + 1 {
    vats.push(Vat::new(i))
  }
  {
    vats,
    wire: Deque([], capacity=128),
    total_messages: 0,
    pipelined_calls: 0,
    proxy_forwards: 0,
    resolved_promises: 0,
  }
}

fn VatRouter::send(self : VatRouter, from_vat : Int, to_vat : Int, msg : RpcMessage) -> Unit {
  self.wire.push_back({ from_vat, to_vat, msg })
}

fn VatRouter::send_bootstrap(self : VatRouter, client_vat : Int, server_vat : Int) -> UInt {
  let cv = self.vats[client_vat]
  let q_id = cv.next_question_id
  cv.next_question_id = q_id + 1U
  cv.questions.set(q_id, {
    question_id: q_id,
    peer_vat: server_vat,
    completed: false,
    finished: false,
    result: None,
    pipelined_count: 0,
  })
  self.send(client_vat, server_vat, Bootstrap(q_id))
  q_id
}

fn VatRouter::send_call(
  self : VatRouter,
  client_vat : Int,
  server_vat : Int,
  target : MessageTarget,
  iface_id : UInt64,
  method_id : Int,
  params : PayloadValue
) -> UInt {
  let cv = self.vats[client_vat]
  let q_id = cv.next_question_id
  cv.next_question_id = q_id + 1U
  cv.questions.set(q_id, {
    question_id: q_id,
    peer_vat: server_vat,
    completed: false,
    finished: false,
    result: None,
    pipelined_count: 0,
  })
  match target {
    PromisedAnswer(parent_q, _) => {
      self.pipelined_calls = self.pipelined_calls + 1
      match cv.questions.get(parent_q) {
        Some(pq) => pq.pipelined_count = pq.pipelined_count + 1
        None => ()
      }
    }
    _ => ()
  }
  self.send(client_vat, server_vat, Call(q_id, target, iface_id, method_id, params))
  q_id
}

fn VatRouter::dispatch_call_to_export(
  self : VatRouter,
  server_vat : Int,
  from_vat : Int,
  q_id : UInt,
  export_id : UInt,
  iface_id : UInt64,
  method_id : Int,
  params : PayloadValue,
  service_fn : (Vat, UInt64, Int, Int, PayloadValue) -> RpcResult
) -> Unit {
  let sv = self.vats[server_vat]
  match sv.exports.get(export_id) {
    None => {
      self.send(server_vat, from_vat, Return(q_id, true, ResException(404, "unknown export")))
    }
    Some(exp) => {
      match exp.endpoint {
        LocalObject(exp_iface, state_id) => {
          let use_iface = if iface_id == 0UL { exp_iface } else { iface_id }
          let res = sv.invoke_local(use_iface, state_id, method_id, params, service_fn)
          match sv.answers.get(q_id) {
            Some(ans) => {
              ans.resolved = true
              ans.result = Some(res)
            }
            None => ()
          }
          self.send(server_vat, from_vat, Return(q_id, true, res))
        }
        RemoteProxy(next_vat, remote_imp_id) => {
          // Level-1 Capability Proxying across Vats
          self.proxy_forwards = self.proxy_forwards + 1
          let proxy_q = self.send_call(
            server_vat,
            next_vat,
            ImportedCap(remote_imp_id),
            iface_id,
            method_id,
            params,
          )
          // Link answer forwarding when proxy_q returns
          sv.answers.set(q_id, {
            answer_id: q_id,
            from_vat,
            resolved: false,
            result: None,
            pending_pipelined: [],
          })
          // Store proxy bridge mapping in embargo_queues keyed by proxy_q + 100000U
          let bridge_key = 100000U + proxy_q
          let list : Array[DeferredPipelineCall] = [{
            from_vat,
            question_id: q_id,
            transform: [],
            iface_id,
            method_id,
            params: PVNull,
          }]
          sv.embargo_queues.set(bridge_key, list)
        }
        PendingPromise(p_id) => {
          let q = match sv.embargo_queues.get(p_id) {
            Some(arr) => arr
            None => {
              let arr : Array[DeferredPipelineCall] = []
              sv.embargo_queues.set(p_id, arr)
              arr
            }
          }
          q.push({
            from_vat,
            question_id: q_id,
            transform: [],
            iface_id,
            method_id,
            params,
          })
        }
        BrokenCap(code) => {
          self.send(server_vat, from_vat, Return(q_id, true, ResException(code, "broken cap")))
        }
      }
    }
  }
}

fn VatRouter::deliver_one(
  self : VatRouter,
  frame : OutboundFrame,
  service_fn : (Vat, UInt64, Int, Int, PayloadValue) -> RpcResult
) -> Unit {
  self.total_messages = self.total_messages + 1
  let v = self.vats[frame.to_vat]

  match frame.msg {
    Bootstrap(q_id) => {
      let res = ResPayload(PVStruct([PVCapRef(0)], [SenderHosted(v.bootstrap_export_id)]))
      v.answers.set(q_id, {
        answer_id: q_id,
        from_vat: frame.from_vat,
        resolved: true,
        result: Some(res),
        pending_pipelined: [],
      })
      self.send(frame.to_vat, frame.from_vat, Return(q_id, false, res))
    }
    Call(q_id, target, iface_id, method_id, params) => {
      match target {
        ImportedCap(exp_id) => {
          v.answers.set(q_id, {
            answer_id: q_id,
            from_vat: frame.from_vat,
            resolved: false,
            result: None,
            pending_pipelined: [],
          })
          self.dispatch_call_to_export(
            frame.to_vat,
            frame.from_vat,
            q_id,
            exp_id,
            iface_id,
            method_id,
            params,
            service_fn,
          )
        }
        PromisedAnswer(ans_id, transform) => {
          v.answers.set(q_id, {
            answer_id: q_id,
            from_vat: frame.from_vat,
            resolved: false,
            result: None,
            pending_pipelined: [],
          })
          match v.answers.get(ans_id) {
            Some(parent_ans) => {
              if parent_ans.resolved {
                v.pipeline_resolutions = v.pipeline_resolutions + 1
                match parent_ans.result {
                  Some(ResPayload(pv)) => {
                    match extract_cap_from_payload(pv, transform) {
                      SenderHosted(exp_id) | SenderPromise(exp_id) => {
                        self.dispatch_call_to_export(
                          frame.to_vat,
                          frame.from_vat,
                          q_id,
                          exp_id,
                          iface_id,
                          method_id,
                          params,
                          service_fn,
                        )
                      }
                      _ => {
                        self.send(
                          frame.to_vat,
                          frame.from_vat,
                          Return(q_id, true, ResException(400, "invalid pipelined pointer")),
                        )
                      }
                    }
                  }
                  _ => {
                    self.send(
                      frame.to_vat,
                      frame.from_vat,
                      Return(q_id, true, ResException(500, "parent failed")),
                    )
                  }
                }
              } else {
                // Defer pipelined call on parent Answer's Question DAG
                parent_ans.pending_pipelined.push({
                  from_vat: frame.from_vat,
                  question_id: q_id,
                  transform,
                  iface_id,
                  method_id,
                  params,
                })
              }
            }
            None => {
              self.send(
                frame.to_vat,
                frame.from_vat,
                Return(q_id, true, ResException(404, "missing answer")),
              )
            }
          }
        }
      }
    }
    Return(ans_id, _rel_params, res) => {
      match v.questions.get(ans_id) {
        Some(q) => {
          q.completed = true
          q.result = Some(res)
          // Check if this Return satisfies a Level-1 proxy bridge
          let bridge_key = 100000U + ans_id
          match v.embargo_queues.get(bridge_key) {
            Some(waiters) => {
              for wi = 0; wi < waiters.length(); wi = wi + 1 {
                let w = waiters[wi]
                match v.answers.get(w.question_id) {
                  Some(a) => {
                    a.resolved = true
                    a.result = Some(res)
                  }
                  None => ()
                }
                self.send(frame.to_vat, w.from_vat, Return(w.question_id, true, res))
              }
              let _ = v.embargo_queues.remove(bridge_key)
            }
            None => ()
          }
        }
        None => ()
      }
      // Also flush any deferred pipelined calls waiting on ans_id if present in answers
      match v.answers.get(ans_id) {
        Some(ans) => {
          if !ans.pending_pipelined.is_empty() {
            v.pipeline_resolutions = v.pipeline_resolutions + ans.pending_pipelined.length()
            for pi = 0; pi < ans.pending_pipelined.length(); pi = pi + 1 {
              let dc = ans.pending_pipelined[pi]
              self.send(
                frame.to_vat,
                dc.from_vat,
                Return(dc.question_id, true, res),
              )
            }
            ans.pending_pipelined.clear()
          }
        }
        None => ()
      }
    }
    Finish(q_id, release_result_caps) => {
      match v.answers.get(q_id) {
        Some(ans) => {
          if release_result_caps {
            match ans.result {
              Some(ResPayload(PVStruct(_, caps))) => {
                for ci = 0; ci < caps.length(); ci = ci + 1 {
                  match caps[ci] {
                    SenderHosted(eid) | SenderPromise(eid) => {
                      match v.exports.get(eid) {
                        Some(exp) => {
                          exp.ref_count = exp.ref_count - 1
                          if exp.ref_count <= 0 {
                            let _ = v.exports.remove(eid)
                            v.releases_processed = v.releases_processed + 1
                          }
                        }
                        None => ()
                      }
                    }
                    _ => ()
                  }
                }
              }
              _ => ()
            }
          }
          let _ = v.answers.remove(q_id)
        }
        None => ()
      }
    }
    Resolve(promise_id, outcome) => {
      self.resolved_promises = self.resolved_promises + 1
      match v.exports.get(promise_id) {
        Some(exp) => {
          match outcome {
            ResolveCap(SenderHosted(target_exp)) => {
              match v.exports.get(target_exp) {
                Some(te) => exp.endpoint = te.endpoint
                None => exp.endpoint = BrokenCap(404)
              }
            }
            ResolveCap(ReceiverHosted(imp_id)) => {
              exp.endpoint = RemoteProxy(frame.from_vat, imp_id)
            }
            ResolveExn(code, _) => exp.endpoint = BrokenCap(code)
            _ => ()
          }
        }
        None => ()
      }
      // Drain any calls queued on this promise
      match v.embargo_queues.get(promise_id) {
        Some(waiters) => {
          for wi = 0; wi < waiters.length(); wi = wi + 1 {
            let dc = waiters[wi]
            self.dispatch_call_to_export(
              frame.to_vat,
              dc.from_vat,
              dc.question_id,
              promise_id,
              dc.iface_id,
              dc.method_id,
              dc.params,
              service_fn,
            )
          }
          let _ = v.embargo_queues.remove(promise_id)
        }
        None => ()
      }
    }
    Release(exp_id, rc) => {
      match v.exports.get(exp_id) {
        Some(exp) => {
          exp.ref_count = exp.ref_count - rc
          if exp.ref_count <= 0 {
            let _ = v.exports.remove(exp_id)
            v.releases_processed = v.releases_processed + 1
          }
        }
        None => ()
      }
    }
    Disembargo(target, kind) => {
      v.disembargo_count = v.disembargo_count + 1
      match kind {
        SenderLoopback(emb_id) => {
          self.send(frame.to_vat, frame.from_vat, Disembargo(target, ReceiverLoopback(emb_id)))
        }
        ReceiverLoopback(emb_id) => {
          match v.embargo_queues.get(emb_id) {
            Some(waiters) => {
              for wi = 0; wi < waiters.length(); wi = wi + 1 {
                let dc = waiters[wi]
                self.send(
                  frame.to_vat,
                  dc.from_vat,
                  Call(dc.question_id, target, dc.iface_id, dc.method_id, dc.params),
                )
              }
              let _ = v.embargo_queues.remove(emb_id)
            }
            None => ()
          }
        }
      }
    }
  }
}

fn VatRouter::drain(
  self : VatRouter,
  service_fn : (Vat, UInt64, Int, Int, PayloadValue) -> RpcResult
) -> Unit {
  let mut steps = 0
  while !self.wire.is_empty() && steps < 20000 {
    steps = steps + 1
    match self.wire.pop_front() {
      Some(frame) => self.deliver_one(frame, service_fn)
      None => break
    }
  }
}
