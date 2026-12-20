module chan;

import coro;

fn int chan_create(Scheduler* s, uint cap) {
    if (s.num_chans >= coro::MAX_CHANS || cap > coro::CHAN_BUF_CAP) {
        s.failed = true;
        return -1;
    }
    int id = (int)s.num_chans;
    s.num_chans++;
    Channel* ch = &s.chans[id];
    ch.active = true;
    ch.closed = false;
    ch.cap = cap;
    ch.head = 0;
    ch.tail = 0;
    ch.count = 0;
    ch.msg_count = 0;
    coro::q_init(&ch.recv_waiters);
    coro::q_init(&ch.send_waiters);
    return id;
}

fn bool chan_send(Scheduler* s, CoroFrame* f, int ch_id, int val) {
    if (f.locals[7] == 1) {
        f.locals[7] = 0;
        return true;
    }
    if (ch_id < 0 || (uint)ch_id >= s.num_chans) return true;
    Channel* ch = &s.chans[ch_id];
    if (ch.closed) return true;

    // Direct zero-copy handoff if a receiver is already waiting
    if (ch.recv_waiters.count > 0) {
        int rid = coro::q_pop(s, &ch.recv_waiters);
        if (rid >= 0) {
            CoroFrame* rf = &s.coros[rid];
            rf.io_val = val;
            rf.io_closed = false;
            // Mark receiver's io_val as pre-delivered by setting locals[7] = 1
            rf.locals[7] = 1;
            ch.msg_count++;
            coro::wake_coro(s, rid);
            return true;
        }
    }

    // Buffered push
    if (ch.cap > 0 && ch.count < ch.cap) {
        ch.buf[ch.tail] = val;
        ch.tail = (ch.tail + 1) % ch.cap;
        ch.count++;
        ch.msg_count++;
        return true;
    }

    // Park sender on intrusive send wait queue
    f.io_val = val;
    f.status = CoroStatus.SUSPENDED_SEND;
    coro::q_push(s, &ch.send_waiters, f.id);
    s.total_parks++;
    return false;
}

fn bool chan_recv(Scheduler* s, CoroFrame* f, int ch_id, int* out_val, bool* out_closed) {
    if (ch_id < 0 || (uint)ch_id >= s.num_chans) {
        *out_val = 0;
        *out_closed = true;
        return true;
    }

    // Check if woken via direct sender handoff
    if (f.locals[7] == 1) {
        f.locals[7] = 0;
        *out_val = f.io_val;
        *out_closed = f.io_closed;
        return true;
    }

    Channel* ch = &s.chans[ch_id];

    // Pop from ring buffer if available
    if (ch.count > 0) {
        int v = ch.buf[ch.head];
        ch.head = (ch.head + 1) % ch.cap;
        ch.count--;

        // If a sender was blocked waiting for buffer space, admit its item now
        if (ch.send_waiters.count > 0) {
            int sid = coro::q_pop(s, &ch.send_waiters);
            if (sid >= 0) {
                CoroFrame* sf = &s.coros[sid];
                ch.buf[ch.tail] = sf.io_val;
                ch.tail = (ch.tail + 1) % ch.cap;
                ch.count++;
                ch.msg_count++;
                sf.locals[7] = 1;
                coro::wake_coro(s, sid);
            }
        }
        *out_val = v;
        *out_closed = false;
        return true;
    }

    // Unbuffered rendezvous with a waiting sender
    if (ch.send_waiters.count > 0) {
        int sid = coro::q_pop(s, &ch.send_waiters);
        if (sid >= 0) {
            CoroFrame* sf = &s.coros[sid];
            *out_val = sf.io_val;
            *out_closed = false;
            ch.msg_count++;
            sf.locals[7] = 1;
            coro::wake_coro(s, sid);
            return true;
        }
    }

    if (ch.closed) {
        *out_val = 0;
        *out_closed = true;
        return true;
    }

    // Park receiver on intrusive recv wait queue
    f.status = CoroStatus.SUSPENDED_RECV;
    coro::q_push(s, &ch.recv_waiters, f.id);
    s.total_parks++;
    return false;
}

fn void chan_close(Scheduler* s, int ch_id) {
    if (ch_id < 0 || (uint)ch_id >= s.num_chans) return;
    Channel* ch = &s.chans[ch_id];
    ch.closed = true;
    while (ch.recv_waiters.count > 0) {
        int rid = coro::q_pop(s, &ch.recv_waiters);
        if (rid >= 0) {
            CoroFrame* rf = &s.coros[rid];
            rf.io_val = 0;
            rf.io_closed = true;
            rf.locals[7] = 1;
            coro::wake_coro(s, rid);
        }
    }
    while (ch.send_waiters.count > 0) {
        int sid = coro::q_pop(s, &ch.send_waiters);
        if (sid >= 0) {
            s.coros[sid].locals[7] = 1;
            coro::wake_coro(s, sid);
        }
    }
}
