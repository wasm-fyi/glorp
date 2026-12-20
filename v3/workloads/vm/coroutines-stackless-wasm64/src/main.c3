module main;

import coro;
import chan;
import tasks;

fn ulong fnv64(ulong h, ulong v) @inline {
    return (h ^ v) * 1099511628211;
}

Scheduler g_sched;

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    // 1. Concurrent Prime Sieve via dynamically spawned daisy-chained coroutines (primes <= 120: 30 primes)
    coro::sched_init(&g_sched);
    int ch_feed = chan::chan_create(&g_sched, 4);
    int ch_sink = chan::chan_create(&g_sched, 4);
    int c_gen = coro::sched_spawn(&g_sched, TaskKind.PRIME_GEN, ch_feed, 120, 0);
    coro::sched_spawn(&g_sched, TaskKind.PRIME_FILTER, ch_feed, ch_sink, 0);
    int c_sink = coro::sched_spawn(&g_sched, TaskKind.PRIME_SINK, ch_sink, 30, 0);
    tasks::run_scheduler(&g_sched, 500000);

    if (g_sched.failed || g_sched.coros[c_gen].status != CoroStatus.DONE) return 0xDEAD0001;
    if (g_sched.coros[c_sink].status != CoroStatus.DONE || g_sched.coros[c_sink].locals[2] != 30) return 0xDEAD0002;
    h = fnv64(h, g_sched.coros[c_sink].acc);
    h = fnv64(h, g_sched.total_steps);
    h = fnv64(h, g_sched.total_parks);
    h = fnv64(h, g_sched.total_wakeups);

    // 2. Multi-stage Producer -> Bounded(4) -> Transformer -> Unbuffered(0) -> Consumer + Supervisor Joins
    coro::sched_init(&g_sched);
    int ch_in = chan::chan_create(&g_sched, 4);
    int ch_mid = chan::chan_create(&g_sched, 0); // unbuffered synchronous rendezvous!
    int p_start = (int)g_sched.num_coros;
    for (int p = 0; p < 4; p++) {
        coro::sched_spawn(&g_sched, TaskKind.PRODUCER, ch_in, p, 32);
    }
    int p_end = (int)g_sched.num_coros;
    coro::sched_spawn(&g_sched, TaskKind.SUPERVISOR, p_start, p_end, ch_in);

    int t_start = (int)g_sched.num_coros;
    for (int t = 0; t < 3; t++) {
        coro::sched_spawn(&g_sched, TaskKind.TRANSFORMER, ch_in, ch_mid, 0);
    }
    int t_end = (int)g_sched.num_coros;
    coro::sched_spawn(&g_sched, TaskKind.SUPERVISOR, t_start, t_end, ch_mid);

    int c0 = coro::sched_spawn(&g_sched, TaskKind.CONSUMER, ch_mid, 0, 0);
    int c1 = coro::sched_spawn(&g_sched, TaskKind.CONSUMER, ch_mid, 0, 0);
    tasks::run_scheduler(&g_sched, 500000);

    if (g_sched.failed || g_sched.coros[c0].status != CoroStatus.DONE || g_sched.coros[c1].status != CoroStatus.DONE) {
        return 0xDEAD0003;
    }
    int total_consumed = g_sched.coros[c0].locals[1] + g_sched.coros[c1].locals[1];
    if (total_consumed != 128) return 0xDEAD0004;
    h = fnv64(h, g_sched.coros[c0].acc ^ g_sched.coros[c1].acc);
    h = fnv64(h, g_sched.total_steps);
    h = fnv64(h, g_sched.total_parks);

    // 3. 16-coroutine Token Ring (4 full laps = 64 hops across unbuffered channels)
    coro::sched_init(&g_sched);
    const int RING_N = 16;
    int[RING_N] rch;
    for (int i = 0; i < RING_N; i++) {
        rch[i] = chan::chan_create(&g_sched, 0);
    }
    int[RING_N] rcoro;
    for (int i = 0; i < RING_N; i++) {
        int in_c = rch[i];
        int out_c = rch[(i + 1) % RING_N];
        int hops = 4;
        int init_tok = (i == 0) ? 1 : 0;
        rcoro[i] = coro::sched_spawn(&g_sched, TaskKind.RING_NODE, in_c, out_c, hops);
        g_sched.coros[rcoro[i]].locals[3] = init_tok;
        g_sched.coros[rcoro[i]].locals[4] = (i == 0) ? 1 : 0;
    }
    tasks::run_scheduler(&g_sched, 500000);
    if (g_sched.failed) return 0xDEAD0005;
    ulong ring_acc = 0;
    for (int i = 0; i < RING_N; i++) {
        if (g_sched.coros[rcoro[i]].status != CoroStatus.DONE) return 0xDEAD0006;
        ring_acc += g_sched.coros[rcoro[i]].acc;
    }
    h = fnv64(h, ring_acc);
    h = fnv64(h, g_sched.total_steps);

    return h;
}
