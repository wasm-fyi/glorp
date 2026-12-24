extern int benchmark() {
    int *ev_start = (int *)1024;
    int *ev_end = (int *)4096;
    int *sess_start = (int *)7168;
    int *sess_end = (int *)10240;
    int u;
    int i;
    int n_ev = 128;
    int timeout = 30;
    int t;
    int dur;
    int gap;
    int scnt;
    int cur_s;
    int cur_e;
    int total_dur = 0;
    int total_sess = 0;
    int rng = 987654321;
    int checksum = 271828182;

    for (u = 0; u < 8; u = u + 1) {
        t = 10;
        for (i = 0; i < n_ev; i = i + 1) {
            rng = rng * 1664525 + 1013904223;
            gap = (rng >> 20) & 63;
            dur = 5 + ((rng >> 14) & 31);
            ev_start[i] = t;
            ev_end[i] = t + dur;
            t = t + gap;
        }

        cur_s = ev_start[0];
        cur_e = ev_end[0];
        scnt = 0;
        for (i = 1; i < n_ev; i = i + 1) {
            if (ev_start[i] <= cur_e + timeout) {
                if (ev_end[i] > cur_e) {
                    cur_e = ev_end[i];
                }
            } else {
                sess_start[scnt] = cur_s;
                sess_end[scnt] = cur_e;
                scnt = scnt + 1;
                cur_s = ev_start[i];
                cur_e = ev_end[i];
            }
        }
        sess_start[scnt] = cur_s;
        sess_end[scnt] = cur_e;
        scnt = scnt + 1;

        for (i = 0; i < scnt; i = i + 1) {
            dur = sess_end[i] - sess_start[i];
            total_dur = total_dur + dur;
            checksum = (checksum * 16777619) ^ (sess_start[i] * 17 + dur);
        }
        total_sess = total_sess + scnt;
    }
    return checksum ^ (total_sess * 4099 + total_dur);
}
