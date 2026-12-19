/// Embedded BEAM actor programs:
/// 1. Selective-receive priority broker (high -> med -> low draining with save-queue skips)
/// 2. 10-actor ring pipeline (60 hops, tail-recursive receive loop, preemptions)
/// 3. Tail-recursive list build/map/fold worker pool (CallOnly zero-stack proof + TMap results)
/// 4. OTP-style supervisor + crashing worker (TryCatch badarith recovery, SpawnLink, TrapExit, Monitor DOWN, WaitTimeout)

pub fn build_benchmark_module() -> BeamModule {
  let m = BeamModule::new()

  let fn_root = m.reserve_fn("root/0", 0)
  let fn_broker = m.reserve_fn("broker/1", 1)
  let fn_broker_drain = m.reserve_fn("broker_drain/4", 4)
  let fn_ring_node = m.reserve_fn("ring_node/0", 0)
  let fn_ring_loop = m.reserve_fn("ring_loop/3", 3)
  let fn_worker = m.reserve_fn("map_fold_worker/4", 4)
  let fn_build_list = m.reserve_fn("build_list/3", 3)
  let fn_map_rev = m.reserve_fn("map_rev/2", 2)
  let fn_foldl = m.reserve_fn("foldl/2", 2)
  let fn_supervisor = m.reserve_fn("supervisor/2", 2)
  let fn_sup_worker = m.reserve_fn("sup_worker/2", 2)
  let fn_safe_div = m.reserve_fn("safe_div/2", 2)
  let fn_monitor_obs = m.reserve_fn("monitor_obs/2", 2)

  // ------------------------------------------------------------------
  // 1. broker/1(ReplyPid in X0):
  //    First waits selectively for {ready} while low/med/high messages pile up in mailbox!
  //    Then tail-calls broker_drain(ReplyPid, high, Acc=0, Weight=3)
  // ------------------------------------------------------------------
  {
    let b = FnBuilder::new()
    b.emit(Allocate(1))
    b.emit(Move(Y(0), SReg(X(0)))) // Y0 = ReplyPid

    let l_wait_ready = b.new_label()
    let l_skip_ready = b.new_label()
    let l_empty_ready = b.new_label()

    b.bind(l_wait_ready)
    b.loop_rec(l_empty_ready)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("ready"))]), l_skip_ready)
    b.emit(RemoveMessage)
    // Start draining {high, Seq, Val} with weight 3
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SLit(TAtom("high"))))
    b.emit(Move(X(2), SLit(TSmallInt(0))))
    b.emit(Move(X(3), SLit(TSmallInt(3))))
    b.emit(CallLast(fn_broker_drain, 4, 1))

    b.bind(l_skip_ready)
    b.loop_rec_end(l_wait_ready)

    b.bind(l_empty_ready)
    b.wait(l_wait_ready)

    m.set_fn_code(fn_broker, b.build())
  }

  // broker_drain/4(X0=ReplyPid, X1=PriorityAtom, X2=Acc, X3=Weight)
  // Uses zero-stack CallOnly tail recursion + selective receive!
  // WaitTimeout(0, ...) drains all matching priority messages currently in mailbox,
  // then moves to next priority (high -> med -> low -> send result).
  {
    let b = FnBuilder::new()
    let l_loop = b.new_label()
    let l_skip = b.new_label()
    let l_done_prio = b.new_label()
    let l_try_med = b.new_label()
    let l_try_low = b.new_label()

    b.bind(l_loop)
    b.loop_rec(l_done_prio)
    // Match {PriorityAtom, _Seq, Val} -> check first element equals X1
    b.match_pat(
      SReg(X(0)),
      PTuple([PBind(X(4)), PBind(X(5)), PBind(X(6))]),
      l_skip,
    )
    // Compare X4 == X1 (wait: X0 is the message; X1..X3 were preserved? Let's check!)
    // Oops! Wait: LoopRec puts message in X(0), overwriting X(0)=ReplyPid!
    // Good thing we checked register conventions right here!
    // Let's keep ReplyPid, PrioAtom, Acc, Weight in Y(0..3) using Allocate(4) + CallLast!
    let _ = (l_skip, l_done_prio, l_try_med, l_try_low)
    m.set_fn_code(fn_broker_drain, [])
  }
  // Rebuild broker_drain cleanly using Y(0..3) + CallLast (still zero stack growth across tail calls!)
  {
    let b = FnBuilder::new()
    b.emit(Allocate(4))
    b.emit(Move(Y(0), SReg(X(0)))) // ReplyPid
    b.emit(Move(Y(1), SReg(X(1)))) // PrioAtom
    b.emit(Move(Y(2), SReg(X(2)))) // Acc
    b.emit(Move(Y(3), SReg(X(3)))) // Weight

    let l_loop = b.new_label()
    let l_skip = b.new_label()
    let l_empty = b.new_label()
    let l_after = b.new_label()
    let l_chk_med = b.new_label()
    let l_chk_low = b.new_label()

    b.bind(l_loop)
    b.loop_rec(l_empty)
    b.match_pat(
      SReg(X(0)),
      PTuple([PBind(X(4)), PBind(X(5)), PBind(X(6))]),
      l_skip,
    )
    b.emit(Bin(X(7), OpEq, SReg(X(4)), SReg(Y(1))))
    b.jump_if_not_true(SReg(X(7)), l_skip)
    // Matched!
    b.emit(RemoveMessage)
    // Acc = Acc * 31 + Val * Weight + Seq
    b.emit(Bin(X(8), OpMul, SReg(Y(2)), SLit(TSmallInt(31))))
    b.emit(Bin(X(9), OpMul, SReg(X(6)), SReg(Y(3))))
    b.emit(Bin(X(8), OpAdd, SReg(X(8)), SReg(X(9))))
    b.emit(Bin(X(8), OpAdd, SReg(X(8)), SReg(X(5))))
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SReg(Y(1))))
    b.emit(Move(X(2), SReg(X(8))))
    b.emit(Move(X(3), SReg(Y(3))))
    b.emit(CallLast(fn_broker_drain, 4, 4))

    b.bind(l_skip)
    b.loop_rec_end(l_loop)

    b.bind(l_empty)
    b.wait_timeout(0, l_loop, l_after)

    b.bind(l_after)
    b.jump_if_atom(SReg(Y(1)), "high", l_chk_med)
    b.jump_if_atom(SReg(Y(1)), "med", l_chk_low)
    // Finished "low": send {broker_done, Acc} to ReplyPid
    b.emit(PutTuple(X(1), [SLit(TAtom("broker_done")), SReg(Y(2))]))
    b.emit(Send(SReg(Y(0)), SReg(X(1))))
    b.emit(Deallocate(4))
    b.emit(Ret)

    b.bind(l_chk_med)
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SLit(TAtom("med"))))
    b.emit(Move(X(2), SReg(Y(2))))
    b.emit(Move(X(3), SLit(TSmallInt(2))))
    b.emit(CallLast(fn_broker_drain, 4, 4))

    b.bind(l_chk_low)
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SLit(TAtom("low"))))
    b.emit(Move(X(2), SReg(Y(2))))
    b.emit(Move(X(3), SLit(TSmallInt(1))))
    b.emit(CallLast(fn_broker_drain, 4, 4))

    m.set_fn_code(fn_broker_drain, b.build())
  }

  // ------------------------------------------------------------------
  // 2. ring_node/0 & ring_loop/3(NodeIdx, NextPid, ReplyPid)
  // ------------------------------------------------------------------
  {
    let b = FnBuilder::new()
    let l_loop = b.new_label()
    let l_skip = b.new_label()
    let l_empty = b.new_label()

    b.bind(l_loop)
    b.loop_rec(l_empty)
    b.match_pat(
      SReg(X(0)),
      PTuple([PLit(TAtom("init")), PIsInt(X(1)), PBind(X(2)), PBind(X(3))]),
      l_skip,
    )
    b.emit(RemoveMessage)
    b.emit(Move(X(0), SReg(X(1))))
    b.emit(Move(X(1), SReg(X(2))))
    b.emit(Move(X(2), SReg(X(3))))
    b.emit(CallOnly(fn_ring_loop, 3))

    b.bind(l_skip)
    b.loop_rec_end(l_loop)

    b.bind(l_empty)
    b.wait(l_loop)
    m.set_fn_code(fn_ring_node, b.build())
  }

  {
    let b = FnBuilder::new()
    b.emit(Allocate(3))
    b.emit(Move(Y(0), SReg(X(0)))) // NodeIdx
    b.emit(Move(Y(1), SReg(X(1)))) // NextPid
    b.emit(Move(Y(2), SReg(X(2)))) // ReplyPid

    let l_loop = b.new_label()
    let l_chk_stop = b.new_label()
    let l_skip = b.new_label()
    let l_empty = b.new_label()
    let l_done = b.new_label()

    b.bind(l_loop)
    b.loop_rec(l_empty)
    b.match_pat(
      SReg(X(0)),
      PTuple([PLit(TAtom("token")), PBind(X(2)), PBind(X(3))]),
      l_chk_stop,
    )
    b.emit(RemoveMessage)
    // NewAcc = (Acc ^ (Hops * 17)) * 13 + NodeIdx
    b.emit(Bin(X(5), OpMul, SReg(X(2)), SLit(TSmallInt(17))))
    b.emit(Bin(X(5), OpBxor, SReg(X(3)), SReg(X(5))))
    b.emit(Bin(X(5), OpMul, SReg(X(5)), SLit(TSmallInt(13))))
    b.emit(Bin(X(5), OpAdd, SReg(X(5)), SReg(Y(0))))
    // Hops - 1
    b.emit(Bin(X(6), OpSub, SReg(X(2)), SLit(TSmallInt(1))))
    b.emit(Bin(X(7), OpLe, SReg(X(6)), SLit(TSmallInt(0))))
    b.jump_if_not_true(SReg(X(7)), l_done)
    // Done: send {ring_done, NewAcc} to ReplyPid and keep waiting for {stop}
    b.emit(PutTuple(X(8), [SLit(TAtom("ring_done")), SReg(X(5))]))
    b.emit(Send(SReg(Y(2)), SReg(X(8))))
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SReg(Y(1))))
    b.emit(Move(X(2), SReg(Y(2))))
    b.emit(CallLast(fn_ring_loop, 3, 3))

    b.bind(l_done)
    b.emit(PutTuple(X(8), [SLit(TAtom("token")), SReg(X(6)), SReg(X(5))]))
    b.emit(Send(SReg(Y(1)), SReg(X(8))))
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SReg(Y(1))))
    b.emit(Move(X(2), SReg(Y(2))))
    b.emit(CallLast(fn_ring_loop, 3, 3))

    b.bind(l_chk_stop)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("stop"))]), l_skip)
    b.emit(RemoveMessage)
    b.emit(Deallocate(3))
    b.emit(Ret)

    b.bind(l_skip)
    b.loop_rec_end(l_loop)

    b.bind(l_empty)
    b.wait(l_loop)

    m.set_fn_code(fn_ring_loop, b.build())
  }

  // ------------------------------------------------------------------
  // 3. Tail-recursive list build / map / fold worker:
  //    build_list/3(X0=N, X1=Start, X2=AccList) -> X0=List (CallOnly!)
  //    map_rev/2(X0=List, X1=AccList) -> X0=MappedList (CallOnly!)
  //    foldl/2(X0=List, X1=AccSum) -> X0=Sum (CallOnly!)
  // ------------------------------------------------------------------
  {
    let b = FnBuilder::new()
    let l_base = b.new_label()
    b.emit(Bin(X(3), OpLe, SReg(X(0)), SLit(TSmallInt(0))))
    b.jump_if_not_true(SReg(X(3)), l_base)
    b.emit(Move(X(0), SReg(X(2))))
    b.emit(Ret)

    b.bind(l_base)
    // Val = Start + N
    b.emit(Bin(X(4), OpAdd, SReg(X(1)), SReg(X(0))))
    b.emit(PutList(X(2), SReg(X(4)), SReg(X(2))))
    b.emit(Bin(X(0), OpSub, SReg(X(0)), SLit(TSmallInt(1))))
    b.emit(CallOnly(fn_build_list, 3))
    m.set_fn_code(fn_build_list, b.build())
  }

  {
    let b = FnBuilder::new()
    let l_done = b.new_label()
    b.match_pat(SReg(X(0)), PCons(PBind(X(2)), PBind(X(3))), l_done)
    // X2 = head, X3 = tail; Mapped = X2 * X2 + 3
    b.emit(Bin(X(4), OpMul, SReg(X(2)), SReg(X(2))))
    b.emit(Bin(X(4), OpAdd, SReg(X(4)), SLit(TSmallInt(3))))
    b.emit(PutList(X(1), SReg(X(4)), SReg(X(1))))
    b.emit(Move(X(0), SReg(X(3))))
    b.emit(CallOnly(fn_map_rev, 2))

    b.bind(l_done)
    b.emit(Move(X(0), SReg(X(1))))
    b.emit(Ret)
    m.set_fn_code(fn_map_rev, b.build())
  }

  // foldl/2: match PNil explicitly before PCons
  {
    let b = FnBuilder::new()
    let l_cons = b.new_label()
    b.match_pat(SReg(X(0)), PNil, l_cons)
    b.emit(Move(X(0), SReg(X(1))))
    b.emit(Ret)

    b.bind(l_cons)
    let l_done = b.new_label()
    b.match_pat(SReg(X(0)), PCons(PBind(X(2)), PBind(X(3))), l_done)
    // Acc = Acc + Head
    b.emit(Bin(X(1), OpAdd, SReg(X(1)), SReg(X(2))))
    b.emit(Move(X(0), SReg(X(3))))
    b.emit(CallOnly(fn_foldl, 2))

    b.bind(l_done)
    b.emit(Move(X(0), SReg(X(1))))
    b.emit(Ret)
    m.set_fn_code(fn_foldl, b.build())
  }

  // map_fold_worker/4(X0=WorkerId, X1=Start, X2=Count, X3=ReplyPid)
  {
    let b = FnBuilder::new()
    b.emit(Allocate(3))
    b.emit(Move(Y(0), SReg(X(0)))) // WorkerId
    b.emit(Move(Y(1), SReg(X(3)))) // ReplyPid
    b.emit(Move(Y(2), SReg(X(2)))) // Count

    // build_list(Count, Start, [])
    b.emit(Move(X(0), SReg(X(2))))
    b.emit(Move(X(2), SLit(TNil)))
    b.emit(Call(fn_build_list, 3))

    // map_rev(List, [])
    b.emit(Move(X(1), SLit(TNil)))
    b.emit(Call(fn_map_rev, 2))

    // foldl(MappedList, 0)
    b.emit(Move(X(1), SLit(TSmallInt(0))))
    b.emit(Call(fn_foldl, 2))

    // Exercise OpRem, OpBand, OpLt, OpGt, IsType, MapPut
    b.emit(Bin(X(3), OpRem, SReg(X(0)), SLit(TSmallInt(97))))
    b.emit(Bin(X(4), OpBand, SReg(X(3)), SLit(TSmallInt(63))))
    b.emit(Bin(X(5), OpLt, SReg(X(4)), SLit(TSmallInt(100))))
    b.emit(Bin(X(6), OpGt, SReg(X(4)), SLit(TSmallInt(-1))))
    b.emit(IsType(X(7), "int", SReg(X(0))))

    // Build TMap #{worker => WorkerId, count => Count, sum => X0} and MapPut tag => X4
    b.emit(PutMap(X(1), [
      (SLit(TAtom("worker")), SReg(Y(0))),
      (SLit(TAtom("count")), SReg(Y(2))),
      (SLit(TAtom("sum")), SReg(X(0))),
    ]))
    b.emit(MapPut(X(1), SReg(X(1)), SLit(TAtom("tag")), SReg(X(4))))
    b.emit(PutTuple(X(2), [SLit(TAtom("worker_res")), SReg(X(1)), SReg(X(5)), SReg(X(6)), SReg(X(7))]))
    b.emit(Send(SReg(Y(1)), SReg(X(2))))
    b.emit(Deallocate(3))
    b.emit(Ret)
    m.set_fn_code(fn_worker, b.build())
  }

  // ------------------------------------------------------------------
  // 4. Supervisor, Supervised Worker (with TryCatch), and Monitor Observer
  // ------------------------------------------------------------------
  // safe_div/2(X0=A, X1=B) -> A / B (raises badarith on B==0)
  {
    let b = FnBuilder::new()
    b.emit(Bin(X(0), OpDiv, SReg(X(0)), SReg(X(1))))
    b.emit(Ret)
    m.set_fn_code(fn_safe_div, b.build())
  }

  // sup_worker/2(X0=SupPid, X1=Gen)
  {
    let b = FnBuilder::new()
    b.emit(Allocate(2))
    b.emit(Move(Y(0), SReg(X(0)))) // SupPid
    b.emit(Move(Y(1), SReg(X(1)))) // Gen

    let l_loop = b.new_label()
    let l_chk_div = b.new_label()
    let l_chk_crash = b.new_label()
    let l_chk_stop = b.new_label()
    let l_skip = b.new_label()
    let l_empty = b.new_label()
    let l_catch_div = b.new_label()
    let l_after_div = b.new_label()

    b.bind(l_loop)
    b.loop_rec(l_empty)
    // {compute, Val}
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("compute")), PBind(X(2))]), l_chk_div)
    b.emit(RemoveMessage)
    b.emit(Bin(X(3), OpMul, SReg(X(2)), SReg(Y(1))))
    b.emit(PutTuple(X(4), [SLit(TAtom("ok")), SReg(Y(1)), SReg(X(3))]))
    b.emit(Send(SReg(Y(0)), SReg(X(4))))
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SReg(Y(1))))
    b.emit(CallLast(fn_sup_worker, 2, 2))

    // {try_div, A, B} -> exercises TryCatch + Wasm 3.0 BeamExc unwinding!
    b.bind(l_chk_div)
    b.match_pat(
      SReg(X(0)),
      PTuple([PLit(TAtom("try_div")), PBind(X(2)), PBind(X(3))]),
      l_chk_crash,
    )
    b.emit(RemoveMessage)
    b.try_catch(l_catch_div)
    b.emit(Move(X(0), SReg(X(2))))
    b.emit(Move(X(1), SReg(X(3))))
    b.emit(Call(fn_safe_div, 2))
    b.emit(TryEnd)
    b.emit(PutTuple(X(4), [SLit(TAtom("div_ok")), SReg(X(0))]))
    b.jump(l_after_div)

    b.bind(l_catch_div)
    b.emit(GetException(X(5), X(6)))
    b.emit(PutTuple(X(4), [SLit(TAtom("recovered")), SReg(X(5)), SReg(X(6))]))

    b.bind(l_after_div)
    b.emit(Send(SReg(Y(0)), SReg(X(4))))
    b.emit(Move(X(0), SReg(Y(0))))
    b.emit(Move(X(1), SReg(Y(1))))
    b.emit(CallLast(fn_sup_worker, 2, 2))

    // {crash, Reason} -> uncaught exit/crash!
    b.bind(l_chk_crash)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("crash")), PBind(X(2))]), l_chk_stop)
    b.emit(RemoveMessage)
    b.emit(Raise("exit", SReg(X(2))))

    // {stop}
    b.bind(l_chk_stop)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("stop"))]), l_skip)
    b.emit(RemoveMessage)
    b.emit(Deallocate(2))
    b.emit(Ret)

    b.bind(l_skip)
    b.loop_rec_end(l_loop)

    b.bind(l_empty)
    b.wait(l_loop)
    m.set_fn_code(fn_sup_worker, b.build())
  }

  // monitor_obs/2(X0=ReplyPid, X1=ExpectedDowns)
  // Collects {'DOWN', Ref, process, Pid, Reason} messages and replies {watching} on {watch, Pid, AckPid}
  {
    let b = FnBuilder::new()
    b.emit(Allocate(3))
    b.emit(Move(Y(0), SReg(X(0)))) // ReplyPid
    b.emit(Move(Y(1), SReg(X(1)))) // Remaining
    b.emit(Move(Y(2), SLit(TSmallInt(0)))) // Score

    // Exercise MakeRef + Monitor/Demonitor lifecycle
    b.emit(SelfPid(X(2)))
    b.emit(Monitor(X(3), SReg(X(2))))
    b.emit(Demonitor(SReg(X(3))))
    b.emit(MakeRef(X(4)))

    let l_loop = b.new_label()
    let l_recv = b.new_label()
    let l_skip = b.new_label()
    let l_empty = b.new_label()
    let l_normal = b.new_label()
    let l_next = b.new_label()

    b.bind(l_loop)
    b.emit(Bin(X(2), OpLe, SReg(Y(1)), SLit(TSmallInt(0))))
    b.jump_if_not_true(SReg(X(2)), l_recv)
    b.emit(PutTuple(X(3), [SLit(TAtom("monitor_done")), SReg(Y(2))]))
    b.emit(Send(SReg(Y(0)), SReg(X(3))))
    b.emit(Deallocate(3))
    b.emit(Ret)

    b.bind(l_recv)
    b.loop_rec(l_empty)
    // Either {watch, Pid, AckPid} or {'DOWN', Ref, process, Pid, Reason}
    let l_chk_down = b.new_label()
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("watch")), PBind(X(3)), PBind(X(4))]), l_chk_down)
    b.emit(RemoveMessage)
    b.emit(Monitor(X(5), SReg(X(3))))
    b.emit(PutTuple(X(6), [SLit(TAtom("watching"))]))
    b.emit(Send(SReg(X(4)), SReg(X(6))))
    b.jump(l_loop)

    b.bind(l_chk_down)
    b.match_pat(
      SReg(X(0)),
      PTuple([
        PLit(TAtom("DOWN")),
        PWildcard,
        PLit(TAtom("process")),
        PWildcard,
        PBind(X(5)),
      ]),
      l_skip,
    )
    b.emit(RemoveMessage)
    b.emit(Bin(Y(1), OpSub, SReg(Y(1)), SLit(TSmallInt(1))))
    b.jump_if_atom(SReg(X(5)), "normal", l_normal)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SLit(TSmallInt(77))))
    b.jump(l_next)

    b.bind(l_normal)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SLit(TSmallInt(11))))

    b.bind(l_next)
    b.jump(l_loop)

    b.bind(l_skip)
    b.loop_rec_end(l_loop)

    b.bind(l_empty)
    b.wait(l_loop)
    m.set_fn_code(fn_monitor_obs, b.build())
  }

  // supervisor/2(X0=ReplyPid, X1=MonitorObsPid)
  {
    let b = FnBuilder::new()
    b.emit(Allocate(4))
    b.emit(Move(Y(0), SReg(X(0)))) // ReplyPid
    b.emit(Move(Y(1), SReg(X(1)))) // MonitorObsPid
    b.emit(Move(Y(2), SLit(TSmallInt(0)))) // Acc

    b.emit(TrapExit(SLit(TAtom("true"))))
    b.emit(SelfPid(X(2)))

    // SpawnLink worker gen 1 & synchronize monitor installation
    b.emit(SpawnLink(Y(3), fn_sup_worker, [SReg(X(2)), SLit(TSmallInt(1))]))
    b.emit(PutTuple(X(3), [SLit(TAtom("watch")), SReg(Y(3)), SReg(X(2))]))
    b.emit(Send(SReg(Y(1)), SReg(X(3))))

    let l_wack1 = b.new_label()
    let l_wack1_s = b.new_label()
    let l_wack1_e = b.new_label()
    let l_send_g1 = b.new_label()
    b.bind(l_wack1)
    b.loop_rec(l_wack1_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("watching"))]), l_wack1_s)
    b.emit(RemoveMessage)
    b.jump(l_send_g1)
    b.bind(l_wack1_s)
    b.loop_rec_end(l_wack1)
    b.bind(l_wack1_e)
    b.wait(l_wack1)

    // Send tasks to gen 1: compute(10), try_div(100, 0)
    b.bind(l_send_g1)
    b.emit(PutTuple(X(4), [SLit(TAtom("compute")), SLit(TSmallInt(10))]))
    b.emit(Send(SReg(Y(3)), SReg(X(4))))
    b.emit(PutTuple(X(4), [SLit(TAtom("try_div")), SLit(TSmallInt(100)), SLit(TSmallInt(0))]))
    b.emit(Send(SReg(Y(3)), SReg(X(4))))

    // Wait for {ok, 1, Val}
    let l_r1 = b.new_label()
    let l_r1_s = b.new_label()
    let l_r1_e = b.new_label()
    b.bind(l_r1)
    b.loop_rec(l_r1_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("ok")), PWildcard, PBind(X(5))]), l_r1_s)
    b.emit(RemoveMessage)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SReg(X(5))))
    let l_r2 = b.new_label()
    b.jump(l_r2)
    b.bind(l_r1_s)
    b.loop_rec_end(l_r1)
    b.bind(l_r1_e)
    b.wait(l_r1)

    // Wait for {recovered, error, badarith}, then send fatal crash(boom)
    let l_r2_s = b.new_label()
    let l_r2_e = b.new_label()
    b.bind(l_r2)
    b.loop_rec(l_r2_e)
    b.match_pat(
      SReg(X(0)),
      PTuple([PLit(TAtom("recovered")), PLit(TAtom("error")), PLit(TAtom("badarith"))]),
      l_r2_s,
    )
    b.emit(RemoveMessage)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SLit(TSmallInt(50))))
    b.emit(PutTuple(X(4), [SLit(TAtom("crash")), SLit(TAtom("boom"))]))
    b.emit(Send(SReg(Y(3)), SReg(X(4))))
    let l_r3 = b.new_label()
    b.jump(l_r3)
    b.bind(l_r2_s)
    b.loop_rec_end(l_r2)
    b.bind(l_r2_e)
    b.wait(l_r2)

    // Wait for {'EXIT', _, boom} and restart worker gen 2!
    let l_r3_s = b.new_label()
    let l_r3_e = b.new_label()
    b.bind(l_r3)
    b.loop_rec(l_r3_e)
    b.match_pat(
      SReg(X(0)),
      PTuple([PLit(TAtom("EXIT")), PWildcard, PLit(TAtom("boom"))]),
      l_r3_s,
    )
    b.emit(RemoveMessage)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SLit(TSmallInt(200))))

    // Restart worker gen 2 & synchronize monitor installation before {stop}
    b.emit(SelfPid(X(2)))
    b.emit(SpawnLink(Y(3), fn_sup_worker, [SReg(X(2)), SLit(TSmallInt(2))]))
    b.emit(PutTuple(X(3), [SLit(TAtom("watch")), SReg(Y(3)), SReg(X(2))]))
    b.emit(Send(SReg(Y(1)), SReg(X(3))))

    let l_wack2 = b.new_label()
    let l_wack2_s = b.new_label()
    let l_wack2_e = b.new_label()
    let l_send_g2 = b.new_label()
    b.bind(l_wack2)
    b.loop_rec(l_wack2_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("watching"))]), l_wack2_s)
    b.emit(RemoveMessage)
    b.jump(l_send_g2)
    b.bind(l_wack2_s)
    b.loop_rec_end(l_wack2)
    b.bind(l_wack2_e)
    b.wait(l_wack2)

    b.bind(l_send_g2)
    b.emit(PutTuple(X(4), [SLit(TAtom("compute")), SLit(TSmallInt(25))]))
    b.emit(Send(SReg(Y(3)), SReg(X(4))))
    b.emit(PutTuple(X(4), [SLit(TAtom("stop"))]))
    b.emit(Send(SReg(Y(3)), SReg(X(4))))
    let l_r4 = b.new_label()
    b.jump(l_r4)
    b.bind(l_r3_s)
    b.loop_rec_end(l_r3)
    b.bind(l_r3_e)
    b.wait(l_r3)

    // Wait for {ok, 2, Val}
    let l_r4_s = b.new_label()
    let l_r4_e = b.new_label()
    b.bind(l_r4)
    b.loop_rec(l_r4_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("ok")), PWildcard, PBind(X(5))]), l_r4_s)
    b.emit(RemoveMessage)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SReg(X(5))))
    let l_r5 = b.new_label()
    b.jump(l_r5)
    b.bind(l_r4_s)
    b.loop_rec_end(l_r4)
    b.bind(l_r4_e)
    b.wait(l_r4)

    // Exercise WaitTimeout(3, ...) on an absent message {never_arrives}
    let l_to_s = b.new_label()
    let l_to_e = b.new_label()
    let l_to_after = b.new_label()
    b.bind(l_r5)
    b.loop_rec(l_to_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("never_arrives"))]), l_to_s)
    b.emit(RemoveMessage)
    b.jump(l_to_after)
    b.bind(l_to_s)
    b.loop_rec_end(l_r5)
    b.bind(l_to_e)
    b.wait_timeout(3, l_r5, l_to_after)

    b.bind(l_to_after)
    b.emit(Bin(Y(2), OpAdd, SReg(Y(2)), SLit(TSmallInt(9))))
    b.emit(PutTuple(X(6), [SLit(TAtom("sup_done")), SReg(Y(2))]))
    b.emit(Send(SReg(Y(0)), SReg(X(6))))
    b.emit(Deallocate(4))
    b.emit(Ret)

    m.set_fn_code(fn_supervisor, b.build())
  }

  // ------------------------------------------------------------------
  // 5. root/0: orchestrates all 4 subsystems concurrently so the scheduler
  //    preemptively interleaves them!
  // ------------------------------------------------------------------
  {
    let b = FnBuilder::new()
    b.emit(Allocate(14))
    b.emit(SelfPid(Y(0))) // RootPid

    // A) Spawn selective-receive broker and enqueue mixed low/med/high messages BEFORE {ready}
    b.emit(Spawn(Y(1), fn_broker, [SReg(Y(0))]))
    let prios = ["low", "med", "high"]
    for i = 0; i < 18; i = i + 1 {
      let prio = prios[i % 3]
      let seq = i + 1
      let val = (i * 7 + 5) % 97
      b.emit(PutTuple(X(1), [SLit(TAtom(prio)), SLit(TSmallInt(seq)), SLit(TSmallInt(val))]))
      b.emit(Send(SReg(Y(1)), SReg(X(1))))
    }
    b.emit(PutTuple(X(1), [SLit(TAtom("ready"))]))
    b.emit(Send(SReg(Y(1)), SReg(X(1))))

    // B) Spawn 10-actor ring (stored in Y(2..11))
    for i = 0; i < 10; i = i + 1 {
      b.emit(Spawn(Y(2 + i), fn_ring_node, []))
    }
    for i = 0; i < 10; i = i + 1 {
      let next_slot = 2 + ((i + 1) % 10)
      b.emit(PutTuple(X(1), [SLit(TAtom("init")), SLit(TSmallInt(i + 1)), SReg(Y(next_slot)), SReg(Y(0))]))
      b.emit(Send(SReg(Y(2 + i)), SReg(X(1))))
    }
    b.emit(PutTuple(X(1), [SLit(TAtom("token")), SLit(TSmallInt(60)), SLit(TSmallInt(42))]))
    b.emit(Send(SReg(Y(2)), SReg(X(1))))

    // C) Spawn 4 tail-recursive map/fold workers
    for w = 0; w < 4; w = w + 1 {
      b.emit(Spawn(X(0), fn_worker, [
        SLit(TSmallInt(w + 1)),
        SLit(TSmallInt(w * 10)),
        SLit(TSmallInt(70)),
        SReg(Y(0)),
      ]))
    }

    // D) Spawn monitor_obs + supervisor
    b.emit(Spawn(Y(12), fn_monitor_obs, [SReg(Y(0)), SLit(TSmallInt(2))]))
    b.emit(Spawn(Y(13), fn_supervisor, [SReg(Y(0)), SReg(Y(12))]))

    // Wait for broker_done
    let l_w1 = b.new_label()
    let l_w1_s = b.new_label()
    let l_w1_e = b.new_label()
    b.bind(l_w1)
    b.loop_rec(l_w1_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("broker_done")), PBind(X(1))]), l_w1_s)
    b.emit(RemoveMessage)
    b.emit(EmitResult("broker", SReg(X(1))))
    let l_w2 = b.new_label()
    b.jump(l_w2)
    b.bind(l_w1_s)
    b.loop_rec_end(l_w1)
    b.bind(l_w1_e)
    b.wait(l_w1)

    // Wait for ring_done, then send {stop} to all 10 ring nodes
    let l_w2_s = b.new_label()
    let l_w2_e = b.new_label()
    b.bind(l_w2)
    b.loop_rec(l_w2_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("ring_done")), PBind(X(1))]), l_w2_s)
    b.emit(RemoveMessage)
    b.emit(EmitResult("ring", SReg(X(1))))
    for i = 0; i < 10; i = i + 1 {
      b.emit(PutTuple(X(2), [SLit(TAtom("stop"))]))
      b.emit(Send(SReg(Y(2 + i)), SReg(X(2))))
    }
    let l_w3 = b.new_label()
    b.jump(l_w3)
    b.bind(l_w2_s)
    b.loop_rec_end(l_w2)
    b.bind(l_w2_e)
    b.wait(l_w2)

    // Wait for all 4 worker_res messages
    let l_w3_done = b.new_label()
    b.bind(l_w3)
    b.emit(Move(Y(12), SLit(TSmallInt(0)))) // reuse Y12 as remaining worker count? wait: Y12 isn't needed anymore!
    b.emit(Move(Y(12), SLit(TSmallInt(4))))
    b.emit(Move(Y(13), SLit(TSmallInt(0)))) // worker sum accumulator
    let l_w3_loop = b.new_label()
    let l_w3_recv = b.new_label()
    let l_w3_s = b.new_label()
    let l_w3_e = b.new_label()
    b.bind(l_w3_loop)
    b.emit(Bin(X(2), OpLe, SReg(Y(12)), SLit(TSmallInt(0))))
    b.jump_if_not_true(SReg(X(2)), l_w3_recv)
    b.emit(EmitResult("workers", SReg(Y(13))))
    b.jump(l_w3_done)

    b.bind(l_w3_recv)
    b.loop_rec(l_w3_e)
    b.match_pat(
      SReg(X(0)),
      PTuple([
        PLit(TAtom("worker_res")),
        PMapHas([(TAtom("sum"), PBind(X(4)))]),
        PLit(TAtom("true")),
        PLit(TAtom("true")),
        PLit(TAtom("true")),
      ]),
      l_w3_s,
    )
    b.emit(GetTupleElem(X(3), SReg(X(0)), 1))
    b.emit(RemoveMessage)
    b.map_get(X(5), SReg(X(3)), SLit(TAtom("tag")), l_w3_s)
    b.emit(Bin(Y(13), OpAdd, SReg(Y(13)), SReg(X(4))))
    b.emit(Bin(Y(13), OpAdd, SReg(Y(13)), SReg(X(5))))
    b.emit(Bin(Y(12), OpSub, SReg(Y(12)), SLit(TSmallInt(1))))
    b.jump(l_w3_loop)
    b.bind(l_w3_s)
    b.loop_rec_end(l_w3_recv)
    b.bind(l_w3_e)
    b.wait(l_w3_recv)

    // Wait for sup_done and monitor_done
    let l_w4 = b.new_label()
    let l_w4_s = b.new_label()
    let l_w4_e = b.new_label()
    b.bind(l_w3_done)
    b.loop_rec(l_w4_e)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("sup_done")), PBind(X(1))]), l_w4_s)
    b.emit(RemoveMessage)
    b.emit(EmitResult("sup", SReg(X(1))))
    b.jump(l_w4)
    b.bind(l_w4_s)
    b.loop_rec_end(l_w3_done)
    b.bind(l_w4_e)
    b.wait(l_w3_done)

    let l_w4_s2 = b.new_label()
    let l_w4_e2 = b.new_label()
    b.bind(l_w4)
    b.loop_rec(l_w4_e2)
    b.match_pat(SReg(X(0)), PTuple([PLit(TAtom("monitor_done")), PBind(X(1))]), l_w4_s2)
    b.emit(RemoveMessage)
    b.emit(EmitResult("monitor", SReg(X(1))))
    b.emit(Deallocate(14))
    b.emit(Ret)
    b.bind(l_w4_s2)
    b.loop_rec_end(l_w4)
    b.bind(l_w4_e2)
    b.wait(l_w4)

    m.set_fn_code(fn_root, b.build())
  }

  m
}
