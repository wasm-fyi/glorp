#include "seif.h"
#include "cJSON.h"
#include "xxhash.h"
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Freestanding sscanf shim for cJSON number formatting/locale */
int sscanf(const char *str, const char *fmt, ...) {
    if (!str || !fmt) return 0;
    va_list ap;
    va_start(ap, fmt);
    int matched = 0;
    if (strcmp(fmt, "%lg") == 0 || strcmp(fmt, "%lf") == 0) {
        double *out = va_arg(ap, double *);
        char *end = NULL;
        double v = strtod(str, &end);
        if (end != str) {
            *out = v;
            matched = 1;
        }
    }
    va_end(ap);
    return matched;
}

/* State layout (dim = 55):
   3 robots x 6 poses? Wait: 3 robots x 3 active pose slots (9 DOF each = 27) + 14 landmarks x 2 DOF (28) = 55 DOF!
   Pose slot base for robot r, slot s: 3 * (r * 3 + s), dim=3 (x, y, theta)
   Landmark l base: 27 + 2 * l, dim=2 (lx, ly)
*/
static int32_t pose_idx(int32_t robot, int32_t slot) {
    return (robot * 3 + (slot % 3)) * 3;
}

static int32_t lm_idx(int32_t lm) {
    return 27 + lm * 2;
}

static double wrap_angle(double a) {
    const double pi = 3.14159265358979323846;
    if (!isfinite(a)) return 0.0;
    a = fmod(a + pi, 2.0 * pi);
    if (a < 0.0) a += 2.0 * pi;
    return a - pi;
}

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} JsonBuf;

static void jbuf_append_n(JsonBuf *jb, const char *s, size_t n) {
    if (jb->len + n + 1 > jb->cap) {
        size_t ncap = jb->cap ? jb->cap * 2 : 16384;
        while (ncap < jb->len + n + 1) ncap *= 2;
        char *nb = (char *)glorp_realloc(jb->data, ncap);
        if (!nb) return;
        jb->data = nb;
        jb->cap = ncap;
    }
    memcpy(jb->data + jb->len, s, n);
    jb->len += n;
    jb->data[jb->len] = '\0';
}

static void jbuf_append(JsonBuf *jb, const char *s) {
    jbuf_append_n(jb, s, strlen(s));
}

static void jbuf_append_int(JsonBuf *jb, int v) {
    char tmp[32];
    snprintf(tmp, sizeof(tmp), "%d", v);
    jbuf_append(jb, tmp);
}

static void jbuf_append_f64(JsonBuf *jb, double v) {
    char tmp[48];
    int neg = 0;
    if (v < 0.0) { neg = 1; v = -v; }
    int64_t scaled = (int64_t)floor(v * 10000000.0 + 0.5);
    int64_t ip = scaled / 10000000LL;
    int64_t fp = scaled % 10000000LL;
    snprintf(tmp, sizeof(tmp), "%s%lld.%07lld", neg ? "-" : "", (long long)ip, (long long)fp);
    jbuf_append(jb, tmp);
}

/* Generate deterministic multi-robot asynchronous telemetry JSON stream */
static char *build_telemetry_json(uint64_t *seed_state) {
    JsonBuf jb = {NULL, 0, 0};
    jbuf_append(&jb, "[");
    int first = 1;

    /* Ground truth landmarks */
    double lm_x[SEIF_NUM_LMS], lm_y[SEIF_NUM_LMS];
    for (int i = 0; i < SEIF_NUM_LMS; i++) {
        double ang = 6.283185307179586 * (double)i / (double)SEIF_NUM_LMS;
        double rad = 5.0 + 2.2 * sin(2.3 * (double)i);
        lm_x[i] = rad * cos(ang);
        lm_y[i] = rad * sin(ang);
    }

    double rx[3] = {-2.5, 2.5, 0.0};
    double ry[3] = {-2.0, -1.5, 3.0};
    double rth[3] = {0.3, 2.1, -1.1};

    for (int step = 0; step < 36; step++) {
        for (int r = 0; r < SEIF_NUM_ROBOTS; r++) {
            double dx = 0.38 * cos(rth[r]) + 0.02 * sin(0.5 * step + r);
            double dy = 0.38 * sin(rth[r]) + 0.02 * cos(0.4 * step + r);
            double dth = 0.14 + 0.03 * sin(0.7 * (double)step + (double)r);

            rx[r] += dx;
            ry[r] += dy;
            rth[r] = wrap_angle(rth[r] + dth);

            /* Odometry packet */
            {
                uint64_t nbits = glorp_splitmix64(seed_state);
                double n1 = ((int32_t)(nbits & 0xFFFF) - 32768) * 1.5e-7;
                double n2 = ((int32_t)((nbits >> 16) & 0xFFFF) - 32768) * 1.5e-7;
                if (!first) jbuf_append(&jb, ",");
                first = 0;
                jbuf_append(&jb, "{\"type\":\"odom\",\"robot\":"); jbuf_append_int(&jb, r);
                jbuf_append(&jb, ",\"step\":"); jbuf_append_int(&jb, step);
                jbuf_append(&jb, ",\"dx\":"); jbuf_append_f64(&jb, dx + n1);
                jbuf_append(&jb, ",\"dy\":"); jbuf_append_f64(&jb, dy + n2);
                jbuf_append(&jb, ",\"dth\":"); jbuf_append_f64(&jb, dth);
                jbuf_append(&jb, "}");
            }

            /* Asynchronous camera bearing observation to 2 nearby landmarks */
            for (int obs = 0; obs < 2; obs++) {
                int lid = (step * 3 + r * 5 + obs * 7) % SEIF_NUM_LMS;
                double ddx = lm_x[lid] - rx[r];
                double ddy = lm_y[lid] - ry[r];
                double dist = sqrt(ddx * ddx + ddy * ddy + 1e-6);
                uint64_t nbits = glorp_splitmix64(seed_state);
                double nb = ((int32_t)(nbits & 0xFFFF) - 32768) * 3.0e-7;

                jbuf_append(&jb, ",{\"type\":\"cam\",\"robot\":"); jbuf_append_int(&jb, r);
                jbuf_append(&jb, ",\"step\":"); jbuf_append_int(&jb, step);
                jbuf_append(&jb, ",\"lm\":"); jbuf_append_int(&jb, lid);
                jbuf_append(&jb, ",\"bearing\":"); jbuf_append_f64(&jb, ddx / dist + nb);
                jbuf_append(&jb, ",\"bearing_y\":"); jbuf_append_f64(&jb, ddy / dist - nb);
                jbuf_append(&jb, "}");
            }

            /* Inter-robot range-bearing observation every 2 steps */
            if ((step + r) % 2 == 0) {
                int other = (r + 1) % SEIF_NUM_ROBOTS;
                double ddx = rx[other] - rx[r];
                double ddy = ry[other] - ry[r];
                double rng = sqrt(ddx * ddx + ddy * ddy + 1e-6);
                uint64_t nbits = glorp_splitmix64(seed_state);
                double nr = ((int32_t)(nbits & 0xFFFF) - 32768) * 4.0e-7;

                jbuf_append(&jb, ",{\"type\":\"range\",\"robot\":"); jbuf_append_int(&jb, r);
                jbuf_append(&jb, ",\"other\":"); jbuf_append_int(&jb, other);
                jbuf_append(&jb, ",\"step\":"); jbuf_append_int(&jb, step);
                jbuf_append(&jb, ",\"range\":"); jbuf_append_f64(&jb, rng + nr);
                jbuf_append(&jb, ",\"bearing\":"); jbuf_append_f64(&jb, atan2(ddy, ddx) - rth[r]);
                jbuf_append(&jb, "}");
            }
        }
    }

    jbuf_append(&jb, "]");
    return jb.data;
}

static uint64_t q64(double x) {
    if (isnan(x)) return 0xDEADBEEFULL;
    return (uint64_t)(int64_t)floor(x * 1e5 + 0.5);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    seif_gc_reset();

    /* Configure cJSON to use glorp's resettable allocator */
    cJSON_Hooks hooks = { glorp_malloc, glorp_free };
    cJSON_InitHooks(&hooks);

    uint64_t seed = 0x5345494646555345ULL;
    char *json_stream = build_telemetry_json(&seed);
    cJSON *packets = cJSON_Parse(json_stream);
    glorp_free(json_stream);
    if (!packets) return 0xBAD00001ULL;

    const int32_t dim = 27 + 2 * SEIF_NUM_LMS; /* 55 */
    SeifState seif;
    seif_init(&seif, dim);

    /* Anchor initial robot poses and rough landmark priors */
    double init_rx[3] = {-2.5, 2.5, 0.0};
    double init_ry[3] = {-2.0, -1.5, 3.0};
    double init_rth[3] = {0.3, 2.1, -1.1};
    for (int r = 0; r < SEIF_NUM_ROBOTS; r++) {
        int p0 = pose_idx(r, 0);
        seif.mu[p0 + 0] = init_rx[r];
        seif.mu[p0 + 1] = init_ry[r];
        seif.mu[p0 + 2] = init_rth[r];
        double H_prior[9] = {1,0,0, 0,1,0, 0,0,1};
        double R_prior[9] = {50,0,0, 0,50,0, 0,0,50};
        double y_prior[3] = {init_rx[r], init_ry[r], init_rth[r]};
        int32_t idx[3] = {p0, p0 + 1, p0 + 2};
        seif_add_info(&seif, idx, 3, H_prior, R_prior, y_prior, 3);
    }

    for (int i = 0; i < SEIF_NUM_LMS; i++) {
        double ang = 6.283185307179586 * (double)i / (double)SEIF_NUM_LMS;
        double rad = 5.0 + 2.2 * sin(2.3 * (double)i);
        int li = lm_idx(i);
        seif.mu[li + 0] = rad * cos(ang) + 0.15;
        seif.mu[li + 1] = rad * sin(ang) - 0.15;
        double H_l[4] = {1,0, 0,1};
        double R_l[4] = {1.5,0, 0,1.5};
        double y_l[2] = {seif.mu[li], seif.mu[li + 1]};
        int32_t idx[2] = {li, li + 1};
        seif_add_info(&seif, idx, 2, H_l, R_l, y_l, 2);
    }

    int32_t cur_slot[3] = {0, 0, 0};

    cJSON *pkt = NULL;
    cJSON_ArrayForEach(pkt, packets) {
        const char *type = cJSON_GetObjectItemCaseSensitive(pkt, "type")->valuestring;
        int r = cJSON_GetObjectItemCaseSensitive(pkt, "robot")->valueint;
        int step = cJSON_GetObjectItemCaseSensitive(pkt, "step")->valueint;

        if (strcmp(type, "odom") == 0) {
            double dx = cJSON_GetObjectItemCaseSensitive(pkt, "dx")->valuedouble;
            double dy = cJSON_GetObjectItemCaseSensitive(pkt, "dy")->valuedouble;
            double dth = cJSON_GetObjectItemCaseSensitive(pkt, "dth")->valuedouble;

            int prev_s = cur_slot[r];
            int next_s = prev_s + 1;
            /* Marginalize oldest pose slot once window of 3 poses is full */
            if (next_s >= 3) {
                int old_base = pose_idx(r, next_s);
                seif_marginalize_block(&seif, old_base, 3);
            }
            int p_prev = pose_idx(r, prev_s);
            int p_next = pose_idx(r, next_s);
            seif.mu[p_next + 0] = seif.mu[p_prev + 0] + dx;
            seif.mu[p_next + 1] = seif.mu[p_prev + 1] + dy;
            seif.mu[p_next + 2] = wrap_angle(seif.mu[p_prev + 2] + dth);

            /* Relative linear odometry Jacobian H = [-I, +I] */
            double H_o[3 * 6] = {
                -1, 0, 0, 1, 0, 0,
                 0,-1, 0, 0, 1, 0,
                 0, 0,-1, 0, 0, 1
            };
            double R_o[9] = {40,0,0, 0,40,0, 0,0,80};
            double y_o[3] = {dx, dy, dth};
            int32_t idx[6] = {p_prev, p_prev+1, p_prev+2, p_next, p_next+1, p_next+2};
            seif_add_info(&seif, idx, 6, H_o, R_o, y_o, 3);
            seif_gc_push_odom(p_prev, p_next, dx, dy, dth, 1.0);
            cur_slot[r] = next_s;
        } else if (strcmp(type, "cam") == 0) {
            int lm = cJSON_GetObjectItemCaseSensitive(pkt, "lm")->valueint;
            double bx = cJSON_GetObjectItemCaseSensitive(pkt, "bearing")->valuedouble;
            double by = cJSON_GetObjectItemCaseSensitive(pkt, "bearing_y")->valuedouble;
            int pr = pose_idx(r, cur_slot[r]);
            int li = lm_idx(lm);

            double ddx = seif.mu[li] - seif.mu[pr];
            double ddy = seif.mu[li + 1] - seif.mu[pr + 1];
            double d2 = ddx * ddx + ddy * ddy + 1e-4;
            double d = sqrt(d2);
            double inv_d = 1.0 / d;
            double inv_d3 = inv_d / d2;

            /* Bearing direction measurement h(x) = [dx/d, dy/d] */
            double h0 = ddx * inv_d, h1 = ddy * inv_d;
            double j_xx = (d2 - ddx * ddx) * inv_d3;
            double j_xy = (-ddx * ddy) * inv_d3;
            double j_yy = (d2 - ddy * ddy) * inv_d3;

            /* H: 2 x 4 over [rx, ry, lx, ly] */
            double H_c[2 * 4] = {
                -j_xx, -j_xy, j_xx, j_xy,
                -j_xy, -j_yy, j_xy, j_yy
            };
            double R_c[4] = {25.0, 0.0, 0.0, 25.0};
            double x_lin[4] = {seif.mu[pr], seif.mu[pr+1], seif.mu[li], seif.mu[li+1]};
            double innov[2] = {bx - h0, by - h1};
            for (int row = 0; row < 2; row++) {
                for (int col = 0; col < 4; col++) {
                    innov[row] += H_c[row * 4 + col] * x_lin[col];
                }
            }
            int32_t idx[4] = {pr, pr+1, li, li+1};
            seif_add_info(&seif, idx, 4, H_c, R_c, innov, 2);
            seif_gc_push_cam(pr, li, bx, 0.75);
        } else if (strcmp(type, "range") == 0) {
            int other = cJSON_GetObjectItemCaseSensitive(pkt, "other")->valueint;
            double rng_m = cJSON_GetObjectItemCaseSensitive(pkt, "range")->valuedouble;
            int p_a = pose_idx(r, cur_slot[r]);
            int p_b = pose_idx(other, cur_slot[other]);

            double ddx = seif.mu[p_b] - seif.mu[p_a];
            double ddy = seif.mu[p_b + 1] - seif.mu[p_a + 1];
            double d = sqrt(ddx * ddx + ddy * ddy + 1e-4);
            double ux = ddx / d, uy = ddy / d;
            double H_r[4] = {-ux, -uy, ux, uy};
            double R_r[1] = {30.0};
            double y_lin = (rng_m - d) + H_r[0]*seif.mu[p_a] + H_r[1]*seif.mu[p_a+1]
                         + H_r[2]*seif.mu[p_b] + H_r[3]*seif.mu[p_b+1];
            int32_t idx[4] = {p_a, p_a+1, p_b, p_b+1};
            seif_add_info(&seif, idx, 4, H_r, R_r, &y_lin, 1);
            seif_gc_push_range(p_a, p_b, rng_m, 0.0, 0.5);
        }

        if ((step % 4 == 3) && r == SEIF_NUM_ROBOTS - 1) {
            seif_recover_mean_pcg(&seif, 24, 1e-7);
        }
    }

    seif_recover_mean_pcg(&seif, 48, 1e-9);
    double gc_energy = seif_gc_eval_energy_tail(seif.mu);
    int32_t gc_cnt = seif_gc_count();

    cJSON_Delete(packets);

    uint64_t mu_hash = XXH64(seif.mu, (size_t)dim * sizeof(double), 0x45494601ULL);
    uint64_t eta_hash = XXH64(seif.eta, (size_t)dim * sizeof(double), 0x45494602ULL);
    uint64_t rec[7] = {
        mu_hash,
        eta_hash,
        q64(gc_energy),
        (uint64_t)gc_cnt,
        (uint64_t)seif.updates_applied,
        (uint64_t)seif.marginalizations,
        (uint64_t)seif.pcg_iters_total
    };
    return XXH64(rec, sizeof(rec), 0x53454946454946ULL);
}
