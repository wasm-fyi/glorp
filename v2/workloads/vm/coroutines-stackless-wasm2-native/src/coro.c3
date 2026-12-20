module coro;

const usz MAX_COROS = 160;
const usz MAX_CHANS = 64;
const usz CHAN_BUF_CAP = 16;

enum CoroStatus : int {
    READY,
    SUSPENDED_RECV,
    SUSPENDED_SEND,
    SUSPENDED_JOIN,
    DONE,
}

enum TaskKind : int {
    PRIME_GEN,
    PRIME_FILTER,
    PRIME_SINK,
    PRODUCER,
    TRANSFORMER,
    CONSUMER,
    RING_NODE,
    SUPERVISOR,
}

enum StepAction : int {
    YIELD,
    PARKED,
    DONE,
}

struct CoroQueue {
    int head;
    int tail;
    uint count;
}

struct CoroFrame {
    int id;
    TaskKind kind;
    CoroStatus status;
    uint state;
    int[8] locals;
    ulong acc;
    int io_val;
    bool io_closed;
    int next;
    int prev;
    bool in_queue;
    CoroQueue join_waiters;
}

struct Channel {
    bool active;
    bool closed;
    uint cap;
    uint head;
    uint tail;
    uint count;
    int[CHAN_BUF_CAP] buf;
    CoroQueue recv_waiters;
    CoroQueue send_waiters;
    ulong msg_count;
}

struct Scheduler {
    CoroFrame[MAX_COROS] coros;
    uint num_coros;
    Channel[MAX_CHANS] chans;
    uint num_chans;
    CoroQueue ready_q;
    ulong total_steps;
    ulong total_yields;
    ulong total_parks;
    ulong total_wakeups;
    bool failed;
}

fn void q_init(CoroQueue* q) @inline {
    q.head = -1;
    q.tail = -1;
    q.count = 0;
}

fn void q_push(Scheduler* s, CoroQueue* q, int cid) {
    CoroFrame* f = &s.coros[cid];
    if (f.in_queue) return;
    f.in_queue = true;
    f.next = -1;
    f.prev = q.tail;
    if (q.tail >= 0) {
        s.coros[q.tail].next = cid;
    } else {
        q.head = cid;
    }
    q.tail = cid;
    q.count++;
}

fn int q_pop(Scheduler* s, CoroQueue* q) {
    int cid = q.head;
    if (cid < 0) return -1;
    CoroFrame* f = &s.coros[cid];
    q.head = f.next;
    if (q.head >= 0) {
        s.coros[q.head].prev = -1;
    } else {
        q.tail = -1;
    }
    f.next = -1;
    f.prev = -1;
    f.in_queue = false;
    q.count--;
    return cid;
}

fn void sched_init(Scheduler* s) {
    s.num_coros = 0;
    s.num_chans = 0;
    q_init(&s.ready_q);
    s.total_steps = 0;
    s.total_yields = 0;
    s.total_parks = 0;
    s.total_wakeups = 0;
    s.failed = false;
}

fn int sched_spawn(Scheduler* s, TaskKind kind, int a0, int a1, int a2) {
    if (s.num_coros >= MAX_COROS) {
        s.failed = true;
        return -1;
    }
    int cid = (int)s.num_coros;
    s.num_coros++;
    CoroFrame* f = &s.coros[cid];
    f.id = cid;
    f.kind = kind;
    f.status = CoroStatus.READY;
    f.state = 0;
    for (usz i = 0; i < 8; i++) f.locals[i] = 0;
    f.locals[0] = a0;
    f.locals[1] = a1;
    f.locals[2] = a2;
    f.acc = 0;
    f.io_val = 0;
    f.io_closed = false;
    f.next = -1;
    f.prev = -1;
    f.in_queue = false;
    q_init(&f.join_waiters);
    q_push(s, &s.ready_q, cid);
    return cid;
}

fn void wake_coro(Scheduler* s, int cid) {
    CoroFrame* f = &s.coros[cid];
    if (f.status == CoroStatus.DONE) return;
    f.status = CoroStatus.READY;
    q_push(s, &s.ready_q, cid);
    s.total_wakeups++;
}

fn bool await_join(Scheduler* s, CoroFrame* waiter, int target_cid) {
    if (target_cid < 0 || (uint)target_cid >= s.num_coros) return true;
    CoroFrame* tgt = &s.coros[target_cid];
    if (tgt.status == CoroStatus.DONE) return true;
    waiter.status = CoroStatus.SUSPENDED_JOIN;
    q_push(s, &tgt.join_waiters, waiter.id);
    s.total_parks++;
    return false;
}

fn void complete_coro(Scheduler* s, CoroFrame* f) {
    f.status = CoroStatus.DONE;
    while (f.join_waiters.count > 0) {
        int wid = q_pop(s, &f.join_waiters);
        if (wid >= 0) wake_coro(s, wid);
    }
}
