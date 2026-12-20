package main

MAX_ACTORS :: 32
READY_CAP  :: 128

ActorState :: enum u8 {
	FREE = 0,
	RUNNABLE = 1,
	WAITING = 2,
	SUSPENDED = 3,
}

ActorRole :: enum u8 {
	SUPERVISOR = 0,
	ROUTER = 1,
	MAP_WORKER = 2,
	REDUCE_WORKER = 3,
	SINK = 4,
	RING_NODE = 5,
}

Actor :: struct {
	pid:              u16,
	role:             ActorRole,
	state:            ActorState,
	supervisor_pid:   u16,
	target_pid:       u16,
	pc:               u32,
	wait_mask:        u32,
	work_rem:         u32,
	pending_seq:      u32,
	pending_val:      u64,
	acc_hash:         u64,
	restarts:         u32,
	reductions_used:  u64,
	preemptions:      u32,
	mailbox:          Mailbox,
}

ReadyQueue :: struct {
	pids:  [READY_CAP]u16,
	head:  u16,
	tail:  u16,
	count: u16,
}

Scheduler :: struct {
	actors:           [MAX_ACTORS]Actor,
	actor_count:      u16,
	ready:            ReadyQueue,
	budget_per_turn:  u32,
	total_turns:      u64,
	total_reductions: u64,
	total_messages:   u64,
	total_preempts:   u64,
	selective_skips:  u32,
	total_restarts:   u32,
	sink_count:       u32,
	sink_digest:      u64,
	ring_hops:        u32,
}

mix64 :: proc "contextless" (h_in: u64, x: u64) -> u64 {
	h := h_in ~ x
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	return h ~ (h >> 33)
}

rq_reset :: proc "contextless" (q: ^ReadyQueue) {
	q.head = 0
	q.tail = 0
	q.count = 0
}

rq_push :: proc "contextless" (q: ^ReadyQueue, pid: u16) -> bool {
	if q.count >= READY_CAP do return false
	q.pids[q.tail] = pid
	q.tail = (q.tail + 1) % READY_CAP
	q.count += 1
	return true
}

rq_pop :: proc "contextless" (q: ^ReadyQueue) -> (u16, bool) {
	if q.count == 0 do return 0, false
	pid := q.pids[q.head]
	q.head = (q.head + 1) % READY_CAP
	q.count -= 1
	return pid, true
}

sched_init :: proc "contextless" (s: ^Scheduler, budget: u32) {
	s.actor_count = 0
	s.budget_per_turn = budget
	s.total_turns = 0
	s.total_reductions = 0
	s.total_messages = 0
	s.total_preempts = 0
	s.selective_skips = 0
	s.total_restarts = 0
	s.sink_count = 0
	s.sink_digest = 0xcbf29ce484222325
	s.ring_hops = 0
	rq_reset(&s.ready)
	for i: u16 = 0; i < MAX_ACTORS; i += 1 {
		s.actors[i].pid = i
		s.actors[i].state = .FREE
		mb_reset(&s.actors[i].mailbox)
	}
}

sched_spawn :: proc "contextless" (s: ^Scheduler, role: ActorRole, supervisor_pid: u16, target_pid: u16) -> u16 {
	pid := s.actor_count
	if pid >= MAX_ACTORS do return 0xFFFF
	s.actor_count += 1
	a := &s.actors[pid]
	a.pid = pid
	a.role = role
	a.state = .RUNNABLE
	a.supervisor_pid = supervisor_pid
	a.target_pid = target_pid
	a.pc = 0
	a.wait_mask = 0xFFFFFFFF
	a.work_rem = 0
	a.pending_seq = 0
	a.pending_val = 0
	a.acc_hash = 0xcbf29ce484222325 ~ u64(pid + 1)
	a.restarts = 0
	a.reductions_used = 0
	a.preemptions = 0
	mb_reset(&a.mailbox)
	rq_push(&s.ready, pid)
	return pid
}

sched_send :: proc "contextless" (s: ^Scheduler, dst_pid: u16, msg: Message) {
	if dst_pid >= s.actor_count do return
	dst := &s.actors[dst_pid]
	if dst.state == .FREE do return
	if mb_push(&dst.mailbox, msg) {
		s.total_messages += 1
		if dst.state == .WAITING {
			bit := u32(1) << u32(msg.tag)
			if (dst.wait_mask & bit) != 0 {
				dst.state = .RUNNABLE
				rq_push(&s.ready, dst_pid)
			}
		}
	}
}

exec_actor_turn :: proc "contextless" (s: ^Scheduler, a: ^Actor) {
	budget := s.budget_per_turn
	for budget > 0 {
		budget -= 1
		a.reductions_used += 1
		s.total_reductions += 1

		switch a.role {
		case .SUPERVISOR:
			msg, ok := mb_pop_any(&a.mailbox)
			if !ok {
				a.state = .WAITING
				a.wait_mask = 1 << u32(MsgTag.EXIT)
				return
			}
			if msg.tag == .EXIT {
				child_pid := u16(msg.arg0)
				if child_pid < s.actor_count {
					child := &s.actors[child_pid]
					child.state = .RUNNABLE
					child.pc = 0
					child.work_rem = 0
					child.restarts += 1
					s.total_restarts += 1
					rq_push(&s.ready, child_pid)
					// Re-dispatch failed task (with cleared fault bit) back to worker
					retry := Message{
						tag = .WORK,
						sender = a.pid,
						reply_to = msg.reply_to,
						seq = msg.seq,
						arg0 = msg.arg1,
						arg1 = 0, // cleared fault flag
					}
					sched_send(s, child_pid, retry)
				}
			}

		case .ROUTER:
			msg, ok := mb_pop_any(&a.mailbox)
			if !ok {
				a.state = .WAITING
				a.wait_mask = 0xFFFFFFFF
				return
			}
			if msg.tag == .WORK {
				// Route round-robin to one of 4 map workers (pids 2..5)
				worker_pid := u16(2 + (msg.seq & 3))
				sched_send(s, worker_pid, msg)
			} else if msg.tag == .FLUSH {
				for w: u16 = 2; w < 6; w += 1 {
					sched_send(s, w, msg)
				}
			}

		case .MAP_WORKER:
			// If mid-task from previous preempted turn, continue consuming budget
			if a.work_rem > 0 {
				a.work_rem -= 1
				a.pending_val = mix64(a.pending_val, u64(a.work_rem) ~ u64(a.pid))
				a.acc_hash = mix64(a.acc_hash, a.pending_val)
				if a.work_rem == 0 {
					reducer_pid := u16(6 + (a.pending_seq & 1))
					sched_send(s, reducer_pid, Message{
						tag = .RESULT,
						sender = a.pid,
						reply_to = a.target_pid,
						seq = a.pending_seq,
						arg0 = a.pending_val,
						arg1 = 1,
					})
				}
				continue
			}

			msg, ok := mb_pop_any(&a.mailbox)
			if !ok {
				a.state = .WAITING
				a.wait_mask = 0xFFFFFFFF
				return
			}
			if msg.tag == .WORK {
				// Simulated deterministic actor fault on poison bit arg1 == 1
				if msg.arg1 == 1 {
					a.state = .SUSPENDED
					sched_send(s, a.supervisor_pid, Message{
						tag = .EXIT,
						sender = a.pid,
						reply_to = msg.reply_to,
						seq = msg.seq,
						arg0 = u64(a.pid),
						arg1 = msg.arg0,
					})
					return
				}
				a.pending_seq = msg.seq
				a.pending_val = msg.arg0
				a.work_rem = u32(4 + (msg.seq % 11)) // exceeds budget on larger tasks -> preempts!
			} else if msg.tag == .FLUSH {
				sched_send(s, u16(6 + (a.pid & 1)), msg)
			}

		case .REDUCE_WORKER:
			// Prioritize RESULT messages using selective receive before FLUSH
			mask := (u32(1) << u32(MsgTag.RESULT)) | (u32(1) << u32(MsgTag.FLUSH))
			msg, ok := mb_pop_selective(&a.mailbox, mask, &s.selective_skips)
			if !ok {
				a.state = .WAITING
				a.wait_mask = mask
				return
			}
			if msg.tag == .RESULT {
				a.acc_hash = mix64(a.acc_hash, msg.arg0 ~ u64(msg.seq))
				a.pc += 1
				sched_send(s, a.target_pid, Message{
					tag = .REDUCE,
					sender = a.pid,
					reply_to = a.pid,
					seq = msg.seq,
					arg0 = a.acc_hash,
					arg1 = msg.arg0,
				})
			} else if msg.tag == .FLUSH {
				a.acc_hash = mix64(a.acc_hash, u64(a.pc))
			}

		case .SINK:
			msg, ok := mb_pop_any(&a.mailbox)
			if !ok {
				a.state = .WAITING
				a.wait_mask = 1 << u32(MsgTag.REDUCE)
				return
			}
			if msg.tag == .REDUCE {
				s.sink_count += 1
				s.sink_digest = mix64(s.sink_digest, msg.arg0 ~ msg.arg1 ~ u64(msg.seq))
				a.acc_hash = mix64(a.acc_hash, msg.arg1)
			}

		case .RING_NODE:
			// Selective receive: process HEARTBEAT out-of-order before PING
			hb_mask := u32(1) << u32(MsgTag.HEARTBEAT)
			msg, ok := mb_pop_selective(&a.mailbox, hb_mask, &s.selective_skips)
			if !ok {
				ping_mask := u32(1) << u32(MsgTag.PING)
				msg, ok = mb_pop_selective(&a.mailbox, ping_mask, &s.selective_skips)
			}
			if !ok {
				a.state = .WAITING
				a.wait_mask = hb_mask | (u32(1) << u32(MsgTag.PING))
				return
			}
			s.ring_hops += 1
			a.acc_hash = mix64(a.acc_hash, msg.arg0 ~ u64(msg.tag))
			if msg.arg1 > 1 {
				next_msg := Message{
					tag = msg.tag,
					sender = a.pid,
					reply_to = msg.reply_to,
					seq = msg.seq + 1,
					arg0 = mix64(msg.arg0, u64(a.pid)),
					arg1 = msg.arg1 - 1,
				}
				sched_send(s, a.target_pid, next_msg)
			}
		}
	}

	// Budget exhausted while actor still has work or queued messages -> preempt & re-enqueue
	if a.state == .RUNNABLE {
		if a.work_rem > 0 || a.mailbox.count > 0 {
			a.preemptions += 1
			s.total_preempts += 1
			rq_push(&s.ready, a.pid)
		} else {
			a.state = .WAITING
			a.wait_mask = 0xFFFFFFFF
		}
	}
}

sched_run :: proc "contextless" (s: ^Scheduler, max_turns: u32) {
	for s.total_turns < u64(max_turns) {
		pid, ok := rq_pop(&s.ready)
		if !ok do break
		a := &s.actors[pid]
		if a.state != .RUNNABLE do continue
		s.total_turns += 1
		exec_actor_turn(s, a)
	}
}
