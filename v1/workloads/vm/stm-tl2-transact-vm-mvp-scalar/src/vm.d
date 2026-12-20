module vm;

import tl2;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);

enum TxStep : ubyte {
    IDLE = 0,
    READ_SRC = 1,
    READ_DST = 2,
    WRITE_BOTH = 3,
    COMMIT = 4,
}

struct WorkerVM {
    TxStep step;
    ushort src_acct;
    ushort dst_acct;
    ulong amount;
    ulong src_val;
    ulong dst_val;
    uint ops_done;
    uint target_ops;
    ulong rng_state;
}

pragma(inline, true)
private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void schedule_next_op(WorkerVM* w) {
    ulong r = splitmix64(w.rng_state);
    // Concentrate transfers across 64 bank accounts to induce realistic contention
    w.src_acct = cast(ushort)(r & 63);
    w.dst_acct = cast(ushort)(((r >> 8) & 63));
    if (w.dst_acct == w.src_acct) {
        w.dst_acct = cast(ushort)((w.src_acct + 1) & 63);
    }
    w.amount = 1UL + ((r >> 16) & 31UL);
    w.step = TxStep.READ_SRC;
}

ulong run_concurrent_stm(StmSystem* stm, uint ops_per_worker) {
    WorkerVM[NUM_WORKERS] wvm;
    for (uint t = 0; t < NUM_WORKERS; t++) {
        wvm[t].step = TxStep.IDLE;
        wvm[t].ops_done = 0;
        wvm[t].target_ops = ops_per_worker;
        wvm[t].rng_state = 0x243f6a8885a308d3UL ^ (cast(ulong)(t + 1) * 0x9e3779b97f4a7c15UL);
        schedule_next_op(&wvm[t]);
        tx_begin(stm, &stm.workers[t]);
    }

    // Interleaved round-robin execution so concurrent transactions overlap in flight
    uint round = 0;
    while (round < 200000) {
        round += 1;
        uint all_done = 1;
        for (uint t = 0; t < NUM_WORKERS; t++) {
            WorkerVM* w = &wvm[t];
            if (w.ops_done >= w.target_ops) continue;
            all_done = 0;
            TxContext* tx = &stm.workers[t];

            final switch (w.step) {
            case TxStep.IDLE:
                tx_begin(stm, tx);
                w.step = TxStep.READ_SRC;
                break;
            case TxStep.READ_SRC:
                if (!tx_read(stm, tx, w.src_acct, &w.src_val)) {
                    // Retry same transfer on abort
                    tx_begin(stm, tx);
                    w.step = TxStep.READ_SRC;
                } else {
                    w.step = TxStep.READ_DST;
                }
                break;
            case TxStep.READ_DST:
                if (!tx_read(stm, tx, w.dst_acct, &w.dst_val)) {
                    tx_begin(stm, tx);
                    w.step = TxStep.READ_SRC;
                } else {
                    w.step = TxStep.WRITE_BOTH;
                }
                break;
            case TxStep.WRITE_BOTH: {
                // Conserve total account sum; also update audit counter in upper words
                ulong delta = (w.src_val >= w.amount) ? w.amount : 0UL;
                tx_write(tx, w.src_acct, w.src_val - delta);
                tx_write(tx, w.dst_acct, w.dst_val + delta);
                ushort audit_slot = cast(ushort)(128 + ((w.src_acct + w.dst_acct) & 127));
                ulong audit_v = 0;
                if (!tx_read(stm, tx, audit_slot, &audit_v)) {
                    tx_begin(stm, tx);
                    w.step = TxStep.READ_SRC;
                } else {
                    tx_write(tx, audit_slot, audit_v + 1UL);
                    w.step = TxStep.COMMIT;
                }
                break;
            }
            case TxStep.COMMIT:
                if (tx_commit(stm, tx)) {
                    w.ops_done += 1;
                    if (w.ops_done < w.target_ops) {
                        schedule_next_op(w);
                        tx_begin(stm, tx);
                    }
                } else {
                    tx_begin(stm, tx);
                    w.step = TxStep.READ_SRC;
                }
                break;
            }
        }
        if (all_done != 0) break;

        // Periodic checkpoint snapshot copy using bulk-memory
        if ((round & 255) == 0) {
            memcpy(stm.snapshot.ptr, stm.mem.ptr, NUM_WORDS * ulong.sizeof);
        }
    }

    // Verify conservation invariant over accounts [0..64)
    ulong init_sum = 0;
    ulong final_sum = 0;
    for (uint i = 0; i < 64; i++) {
        init_sum += 1000UL + cast(ulong)((i * 13) & 63);
        final_sum += stm.mem[i];
    }
    if (init_sum != final_sum) {
        return 0xDEAD0002UL;
    }
    return final_sum;
}
