/// Entry point for beam-erlang-actor-emu: builds fresh BEAM module & scheduler,
/// runs concurrent actor programs, verifies all VM invariants, and returns a 64-bit checksum.

pub fn benchmark() -> Int64 {
  let mod = build_benchmark_module()
  let sched = BeamScheduler::new(mod)
  let root_fn = mod.fn_id("root/0")
  let _ = sched.spawn_proc(root_fn, [])
  sched.run_until_idle(10000)

  // Verify every actor completed and emitted expected results
  let broker_res = match sched.results.get("broker") {
    Some(t) => term_hash(t)
    None => abort("missing broker result")
  }
  let ring_res = match sched.results.get("ring") {
    Some(t) => term_hash(t)
    None => abort("missing ring result")
  }
  let workers_res = match sched.results.get("workers") {
    Some(t) => term_hash(t)
    None => abort("missing workers result")
  }
  let sup_res = match sched.results.get("sup") {
    Some(t) =>
      match term_to_i64(t) {
        Some(v) => {
          // 10*1 + 50 + 200 + 25*2 + 9 = 319
          if v != 319L {
            abort("unexpected supervisor result")
          }
          v
        }
        None => abort("supervisor result not int")
      }
    None => abort("missing supervisor result")
  }
  let monitor_res = match sched.results.get("monitor") {
    Some(t) =>
      match term_to_i64(t) {
        Some(v) => {
          // 77 (boom) + 11 (normal) = 88
          if v != 88L {
            abort("unexpected monitor result")
          }
          v
        }
        None => abort("monitor result not int")
      }
    None => abort("missing monitor result")
  }

  // Verify all processes exited cleanly
  for i = 0; i < sched.procs.length(); i = i + 1 {
    match sched.procs[i].status {
      PExited => ()
      _ => abort("BEAM process did not terminate cleanly")
    }
  }

  // Runtime invariants proving preemptions, selective-receive skips, zero-stack tail calls,
  // exception handling, exit/down signals, and WaitTimeout timeouts all executed!
  if sched.total_preemptions == 0 ||
    sched.selective_skips == 0 ||
    sched.tail_calls < 200 ||
    sched.max_frame_depth_overall > 4 ||
    sched.exceptions_caught == 0 ||
    sched.exit_signals_delivered == 0 ||
    sched.down_signals_delivered == 0 ||
    sched.timeouts_fired == 0 ||
    sched.spawns < 15 {
    abort("BEAM VM invariant violated")
  }

  let mut h = broker_res
  h = mix_hash64(h, ring_res)
  h = mix_hash64(h, workers_res)
  h = mix_hash64(h, sup_res)
  h = mix_hash64(h, monitor_res)
  h = mix_hash64(h, sched.total_reductions)
  h = mix_hash64(h, sched.total_preemptions.to_int64())
  h = mix_hash64(h, sched.tail_calls.to_int64())
  h = mix_hash64(h, sched.regular_calls.to_int64())
  h = mix_hash64(h, sched.messages_sent.to_int64())
  h = mix_hash64(h, sched.selective_skips.to_int64())
  h = mix_hash64(h, sched.spawns.to_int64())
  h = mix_hash64(h, sched.exceptions_raised.to_int64())
  h = mix_hash64(h, sched.exceptions_caught.to_int64())
  h = mix_hash64(h, sched.exit_signals_delivered.to_int64())
  h = mix_hash64(h, sched.down_signals_delivered.to_int64())
  h = mix_hash64(h, sched.timeouts_fired.to_int64())
  h
}
