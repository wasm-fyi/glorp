module main;
import gorilla;
import series_gen;

const usz SERIES_LEN = 512;
const usz BUF_CAP = 12288;

long[SERIES_LEN] g_src_ts;
double[SERIES_LEN] g_src_val;
long[SERIES_LEN] g_dec_ts;
double[SERIES_LEN] g_dec_val;
char[BUF_CAP] g_comp_buf;

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    return (h ^ v) * 0x100000001b3ul;
}

fn ulong fnv1a_bytes(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3ul;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 0xcbf29ce484222325ul;

    for (int profile = 0; profile < 4; profile++) {
        ulong seed = 0x476F_7269_6C6C_6131ul + (ulong)profile * 0x9e3779b97f4a7c15ul;
        if (profile == 0) {
            series_gen::gen_cpu_metrics(&g_src_ts[0], &g_src_val[0], SERIES_LEN, seed);
        } else if (profile == 1) {
            series_gen::gen_sensor_wave(&g_src_ts[0], &g_src_val[0], SERIES_LEN, seed);
        } else if (profile == 2) {
            series_gen::gen_plateau_gauge(&g_src_ts[0], &g_src_val[0], SERIES_LEN, seed);
        } else {
            series_gen::gen_adversarial_series(&g_src_ts[0], &g_src_val[0], SERIES_LEN, seed);
        }

        usz comp_len = gorilla::compress(&g_src_ts[0], &g_src_val[0], SERIES_LEN, &g_comp_buf[0], BUF_CAP);
        if (comp_len == 0 || comp_len >= BUF_CAP) {
            return 0xDEAD000100000001ul + (ulong)profile;
        }
        // Profiles 0..2 must compress well below raw 16B/sample = 8192 bytes
        if (profile < 3 && comp_len >= 4096) {
            return 0xDEAD000200000001ul + (ulong)profile;
        }

        usz dec_count = gorilla::decompress(&g_comp_buf[0], comp_len, &g_dec_ts[0], &g_dec_val[0], SERIES_LEN);
        if (dec_count != SERIES_LEN) {
            return 0xDEAD000300000001ul + (ulong)profile;
        }

        for (usz i = 0; i < SERIES_LEN; i++) {
            ulong sb = gorilla::dbl_to_u64(g_src_val[i]);
            ulong db = gorilla::dbl_to_u64(g_dec_val[i]);
            if (g_dec_ts[i] != g_src_ts[i] || db != sb) {
                return 0xDEAD000400000001ul + (ulong)i;
            }
            h = fnv1a_u64(h, (ulong)g_dec_ts[i]);
            h = fnv1a_u64(h, db);
        }

        h = fnv1a_u64(h, (ulong)comp_len);
        h = fnv1a_bytes(h, &g_comp_buf[0], comp_len);
    }

    return h;
}
