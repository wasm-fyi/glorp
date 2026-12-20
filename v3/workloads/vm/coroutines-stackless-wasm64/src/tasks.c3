module tasks;

import coro;
import chan;

// State-machine dispatch for stackless asymmetric coroutines.
// Each state machine suspends cleanly at chan_send/chan_recv/await_join/yield
// preserving locals[] across resumptions.

fn StepAction step_prime_gen(Scheduler* s, CoroFrame* f) {
    // locals[0] = out_ch, locals[1] = limit, locals[2] = i
    switch (f.state) {
        case 0:
            f.locals[2] = 2;
            f.state = 1;
            return StepAction.YIELD;
        case 1:
            if (f.locals[2] > f.locals[1]) {
                chan::chan_close(s, f.locals[0]);
                return StepAction.DONE;
            }
            if (!chan::chan_send(s, f, f.locals[0], f.locals[2])) {
                return StepAction.PARKED;
            }
            f.locals[2]++;
            f.acc++;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_prime_filter(Scheduler* s, CoroFrame* f) {
    // locals[0] = in_ch, locals[1] = sink_ch
    // locals[2] = prime, locals[3] = out_ch, locals[4] = cand
    int val = 0;
    bool closed = false;
    switch (f.state) {
        case 0:
            // Read first value from in_ch -> becomes this filter's prime
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) {
                return StepAction.DONE;
            }
            f.locals[2] = val;
            f.locals[3] = -1;
            f.state = 1;
            return StepAction.YIELD;
        case 1:
            // Report discovered prime to sink_ch
            if (!chan::chan_send(s, f, f.locals[1], f.locals[2])) {
                return StepAction.PARKED;
            }
            f.state = 2;
            return StepAction.YIELD;
        case 2:
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) {
                if (f.locals[3] >= 0) {
                    chan::chan_close(s, f.locals[3]);
                }
                return StepAction.DONE;
            }
            if (val % f.locals[2] != 0) {
                if (f.locals[3] < 0) {
                    int next_ch = chan::chan_create(s, 2);
                    f.locals[3] = next_ch;
                    coro::sched_spawn(s, TaskKind.PRIME_FILTER, next_ch, f.locals[1], 0);
                }
                f.locals[4] = val;
                f.state = 3;
                return StepAction.YIELD;
            }
            f.acc++;
            return StepAction.YIELD;
        case 3:
            if (!chan::chan_send(s, f, f.locals[3], f.locals[4])) {
                return StepAction.PARKED;
            }
            f.acc++;
            f.state = 2;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_prime_sink(Scheduler* s, CoroFrame* f) {
    // locals[0] = sink_ch, locals[1] = expected_count, locals[2] = seen_count
    int val = 0;
    bool closed = false;
    switch (f.state) {
        case 0:
            if (f.locals[2] >= f.locals[1]) {
                return StepAction.DONE;
            }
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) {
                return StepAction.DONE;
            }
            f.locals[2]++;
            f.acc = (f.acc * 1315423911ul) ^ (ulong)val;
            if (f.locals[2] >= f.locals[1]) {
                return StepAction.DONE;
            }
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_producer(Scheduler* s, CoroFrame* f) {
    // locals[0] = out_ch, locals[1] = prod_id, locals[2] = count, locals[3] = i
    switch (f.state) {
        case 0:
            f.locals[3] = 0;
            f.state = 1;
            return StepAction.YIELD;
        case 1:
            if (f.locals[3] >= f.locals[2]) {
                return StepAction.DONE;
            }
            int item = (f.locals[1] + 1) * 1000 + f.locals[3] * 17 + 5;
            if (!chan::chan_send(s, f, f.locals[0], item)) {
                return StepAction.PARKED;
            }
            f.acc += (ulong)item;
            f.locals[3]++;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_transformer(Scheduler* s, CoroFrame* f) {
    // locals[0] = in_ch, locals[1] = out_ch (unbuffered rendezvous!), locals[2] = cur_val
    int val = 0;
    bool closed = false;
    switch (f.state) {
        case 0:
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) {
                return StepAction.DONE;
            }
            f.locals[2] = (val * 3) ^ 0x5A;
            f.state = 1;
            return StepAction.YIELD;
        case 1:
            if (!chan::chan_send(s, f, f.locals[1], f.locals[2])) {
                return StepAction.PARKED;
            }
            f.acc += (ulong)(uint)f.locals[2];
            f.state = 0;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_consumer(Scheduler* s, CoroFrame* f) {
    // locals[0] = in_ch, locals[1] = count_consumed
    int val = 0;
    bool closed = false;
    switch (f.state) {
        case 0:
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) {
                return StepAction.DONE;
            }
            f.locals[1]++;
            f.acc ^= ((ulong)(uint)val * 1099511628211ul);
            f.acc = (f.acc << 7) | (f.acc >> 57);
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_ring_node(Scheduler* s, CoroFrame* f) {
    // locals[0] = in_ch, locals[1] = out_ch, locals[2] = hops_left, locals[3] = token, locals[4] = is_init
    int val = 0;
    bool closed = false;
    switch (f.state) {
        case 0:
            if (f.locals[4] != 0) {
                f.state = 2;
                return StepAction.YIELD;
            }
            f.state = 1;
            return StepAction.YIELD;
        case 1:
            if (f.locals[2] <= 0) {
                return StepAction.DONE;
            }
            if (!chan::chan_recv(s, f, f.locals[0], &val, &closed)) {
                return StepAction.PARKED;
            }
            if (closed) return StepAction.DONE;
            f.locals[3] = val + 1;
            f.acc += (ulong)f.locals[3];
            f.locals[2]--;
            if (f.locals[2] <= 0 && f.locals[4] != 0) {
                return StepAction.DONE;
            }
            f.state = 2;
            return StepAction.YIELD;
        case 2:
            if (!chan::chan_send(s, f, f.locals[1], f.locals[3])) {
                return StepAction.PARKED;
            }
            if (f.locals[2] <= 0) {
                return StepAction.DONE;
            }
            f.state = 1;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn StepAction step_supervisor(Scheduler* s, CoroFrame* f) {
    // Joins producer group [locals[0] .. locals[1]), then closes ch locals[2]
    switch (f.state) {
        case 0:
            if (f.locals[0] >= f.locals[1]) {
                chan::chan_close(s, f.locals[2]);
                return StepAction.DONE;
            }
            if (!coro::await_join(s, f, f.locals[0])) {
                return StepAction.PARKED;
            }
            f.acc += s.coros[f.locals[0]].acc;
            f.locals[0]++;
            return StepAction.YIELD;
        default:
            return StepAction.DONE;
    }
}

fn void run_scheduler(Scheduler* s, ulong max_steps) {
    while (s.ready_q.count > 0 && s.total_steps < max_steps && !s.failed) {
        int cid = coro::q_pop(s, &s.ready_q);
        if (cid < 0) break;
        CoroFrame* f = &s.coros[cid];
        if (f.status != CoroStatus.READY) continue;

        s.total_steps++;
        StepAction act = StepAction.DONE;
        switch (f.kind) {
            case TaskKind.PRIME_GEN:   act = step_prime_gen(s, f);
            case TaskKind.PRIME_FILTER: act = step_prime_filter(s, f);
            case TaskKind.PRIME_SINK:  act = step_prime_sink(s, f);
            case TaskKind.PRODUCER:    act = step_producer(s, f);
            case TaskKind.TRANSFORMER: act = step_transformer(s, f);
            case TaskKind.CONSUMER:    act = step_consumer(s, f);
            case TaskKind.RING_NODE:   act = step_ring_node(s, f);
            case TaskKind.SUPERVISOR:  act = step_supervisor(s, f);
        }

        if (act == StepAction.YIELD) {
            s.total_yields++;
            if (f.status == CoroStatus.READY) {
                coro::q_push(s, &s.ready_q, cid);
            }
        } else if (act == StepAction.DONE) {
            coro::complete_coro(s, f);
        }
        // StepAction.PARKED: already placed on channel/join wait queue
    }
}
