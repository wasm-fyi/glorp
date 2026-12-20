module main;

import pop3;

Maildrop g_drop;
Pop3Session g_sess;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_bytes(ulong h, char* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= (ulong)p[i];
        h *= 1099511628211;
    }
    return h;
}

fn void populate_maildrop(Maildrop* d, uint count) {
    d.init();
    char[24] uidl;
    char[128] hdr;
    char[256] body;

    for (uint i = 0; i < count; i++) {
        // UIDL: "msg-00XX"
        uidl[0] = 'm'; uidl[1] = 's'; uidl[2] = 'g'; uidl[3] = '-';
        uidl[4] = (char)('0' + ((i / 10) % 10));
        uidl[5] = (char)('0' + (i % 10));
        uidl[6] = '-';
        uidl[7] = (char)('a' + (i % 26));
        uidl[8] = (char)('a' + ((i * 7) % 26));

        // Header
        char* hbase = "From: peer@net.org\r\nSubject: Alert ";
        uint hlen = 0;
        for (uint k = 0; k < 37; k++) hdr[hlen++] = hbase[k];
        hdr[hlen++] = (char)('0' + ((i / 10) % 10));
        hdr[hlen++] = (char)('0' + (i % 10));
        hdr[hlen++] = '\r';
        hdr[hlen++] = '\n';

        // Body with dot-stuffing trigger on every 3rd message
        uint blen = 0;
        char* l1 = "Line 1 payload ok\r\n";
        for (uint k = 0; k < 19; k++) body[blen++] = l1[k];
        if ((i % 3) == 0) {
            char* ldot = ".hidden-dot-line\r\n";
            for (uint k = 0; k < 18; k++) body[blen++] = ldot[k];
        }
        char* l2 = "Line 2 sequence tail\r\nLine 3 end\r\n";
        for (uint k = 0; k < 34; k++) body[blen++] = l2[k];

        d.add_msg(&uidl[0], 9, &hdr[0], hlen, &body[0], blen);
    }
    d.rebuild_uidl_index();
}

fn ulong run_kat(ulong h) {
    populate_maildrop(&g_drop, 6);
    g_sess.init(&g_drop);

    // 1. STAT before auth must fail (-ERR)
    g_sess.exec_line("STAT", 4);
    if (g_sess.err_count != 1) return 0xDEAD0001;

    // 2. Wrong password returns to AUTH_USER, then valid USER + PASS succeeds
    g_sess.exec_line("USER alice", 10);
    g_sess.exec_line("PASS wrong", 10);
    if (g_sess.state != Pop3State.AUTH_USER || g_sess.err_count != 2) return 0xDEAD0002;

    g_sess.exec_line("USER alice", 10);
    g_sess.exec_line("PASS secret99", 13);
    if (g_sess.state != Pop3State.TRANSACTION || !g_sess.locked) return 0xDEAD0003;

    // 3. DELE 2, then RSET restores message 2
    g_sess.exec_line("DELE 2", 6);
    g_sess.exec_line("RETR 2", 6);
    if (g_sess.err_count != 3) return 0xDEAD0004;
    g_sess.exec_line("RSET", 4);
    if (g_sess.deleted_mask != 0) return 0xDEAD0005;
    g_sess.exec_line("RETR 2", 6);
    if (g_sess.resp[0] != '+') return 0xDEAD0006;

    // 4. TOP 1 1 must include dot-stuffed "..hidden-dot-line"
    g_sess.exec_line("TOP 1 1", 7);
    h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);

    // 5. DELE 1 & DELE 4, then QUIT commits soft-deletes (6 -> 4 remaining)
    g_sess.exec_line("DELE 1", 6);
    g_sess.exec_line("DELE 4", 6);
    g_sess.exec_line("QUIT", 4);
    if (g_sess.state != Pop3State.CLOSED || g_drop.count != 4 || g_sess.committed_deletes != 2) {
        return 0xDEAD0007;
    }

    // 6. Verify UIDL binary index still finds surviving msg-02-co (i=2 -> 'c','o')
    ulong uh = pop3::hash_bytes("msg-02-co", 9);
    if (g_drop.find_by_uidl_hash(uh) < 0) return 0xDEAD0008;

    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;
    h = run_kat(h);
    if ((h >> 16) == 0xDEAD) return h;

    // Full multi-session maildrop workload (40 messages across 5 sessions)
    populate_maildrop(&g_drop, 40);

    char[32] cmd;
    for (uint sess = 0; sess < 5; sess++) {
        g_sess.init(&g_drop);
        g_sess.exec_line("NOOP", 4);
        h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);

        g_sess.exec_line("USER alice", 10);
        g_sess.exec_line("PASS secret99", 13);
        g_sess.exec_line("STAT", 4);
        h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);
        g_sess.exec_line("LIST", 4);
        h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);
        g_sess.exec_line("UIDL", 4);
        h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);

        uint cur_cnt = g_drop.count;
        for (uint m = 1; m <= cur_cnt; m++) {
            // Format "RETR <m>" or "TOP <m> 2"
            if ((m & 1) == 0) {
                cmd[0] = 'R'; cmd[1] = 'E'; cmd[2] = 'T'; cmd[3] = 'R'; cmd[4] = ' ';
                uint p = 5;
                if (m >= 10) cmd[p++] = (char)('0' + (m / 10));
                cmd[p++] = (char)('0' + (m % 10));
                g_sess.exec_line(&cmd[0], p);
            } else {
                cmd[0] = 'T'; cmd[1] = 'O'; cmd[2] = 'P'; cmd[3] = ' ';
                uint p = 4;
                if (m >= 10) cmd[p++] = (char)('0' + (m / 10));
                cmd[p++] = (char)('0' + (m % 10));
                cmd[p++] = ' ';
                cmd[p++] = '2';
                g_sess.exec_line(&cmd[0], p);
            }
            h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);

            if ((m % 5) == 1) {
                cmd[0] = 'D'; cmd[1] = 'E'; cmd[2] = 'L'; cmd[3] = 'E'; cmd[4] = ' ';
                uint p = 5;
                if (m >= 10) cmd[p++] = (char)('0' + (m / 10));
                cmd[p++] = (char)('0' + (m % 10));
                g_sess.exec_line(&cmd[0], p);
                h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);
            }
        }

        // Session 2 rolls back deletes with RSET; other sessions commit via QUIT
        if (sess == 2) {
            g_sess.exec_line("RSET", 4);
            h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);
        }
        g_sess.exec_line("QUIT", 4);
        h = fnv1a64_bytes(h, &g_sess.resp[0], g_sess.resp_len);
        h = fnv1a64_u64(h, (ulong)g_sess.ok_count);
        h = fnv1a64_u64(h, (ulong)g_sess.err_count);
        h = fnv1a64_u64(h, (ulong)g_sess.committed_deletes);
        h = fnv1a64_u64(h, (ulong)g_drop.count);
    }

    return h;
}
