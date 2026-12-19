#include "glorp_shim.h"
#include "cJSON.h"
#include "xxhash.h"
#include "bdt.hpp"
#include "math.h"
#include "string.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

static const char BDT_CURVE_JSON[] =
    "{"
    "\"dt\":0.25,"
    "\"n_steps\":40,"
    "\"anchors\":[0.0495,0.0482,0.0460,0.0442,0.0430,0.0426,0.0432,0.0441,0.0450,0.0458,0.0462],"
    "\"vols\":[0.185,0.180,0.172,0.165,0.158,0.152,0.147,0.143,0.140,0.138,0.136]"
    "}";

static void build_bond_book(CallableBond *book, int n_bonds) {
    uint64_t rng = 0x243F6A8885A308D3ULL;
    for (int i = 0; i < n_bonds; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        CallableBond &b = book[i];
        b.par = 100.0;
        b.coupon_rate = 0.040 + static_cast<double>(r1 % 45) * 0.001;
        b.freq = ((i % 3) == 0) ? 4 : 2;
        b.maturity_steps = 16 + (i % 7) * 4; /* 4y .. 10y */
        if (b.maturity_steps > 40) b.maturity_steps = 40;

        /* Embedded Bermudan step-down call schedule after lockout */
        int lockout = b.maturity_steps / 3;
        b.n_calls = 4;
        for (int c = 0; c < b.n_calls; c++) {
            b.calls[c].step = lockout + c * ((b.maturity_steps - lockout) / 4);
            b.calls[c].call_price = 104.0 - static_cast<double>(c) * 1.0;
        }

        /* Put schedule on half of the bonds */
        if ((i & 1) == 0) {
            b.n_puts = 2;
            b.puts[0] = { lockout + 4, 97.5 };
            b.puts[1] = { lockout + 12, 99.0 };
        } else {
            b.n_puts = 0;
        }

        /* Synthetic market price around par +/- spread */
        double tilt = static_cast<double>(static_cast<int64_t>(r2 % 700) - 350) * 0.01;
        b.market_price = 99.5 + tilt;
    }
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    cJSON *root = cJSON_Parse(BDT_CURVE_JSON);
    if (!root) return 0xBAD00002ULL;

    BdtLattice lat;
    memset(&lat, 0, sizeof(lat));
    lat.dt = cJSON_GetObjectItemCaseSensitive(root, "dt")->valuedouble;
    lat.n_steps = cJSON_GetObjectItemCaseSensitive(root, "n_steps")->valueint;

    cJSON *j_anchors = cJSON_GetObjectItemCaseSensitive(root, "anchors");
    cJSON *j_vols = cJSON_GetObjectItemCaseSensitive(root, "vols");
    double anchors[11], vols[11];
    for (int k = 0; k < 11; k++) {
        anchors[k] = cJSON_GetArrayItem(j_anchors, k)->valuedouble;
        vols[k] = cJSON_GetArrayItem(j_vols, k)->valuedouble;
    }
    cJSON_Delete(root);

    for (int i = 0; i <= lat.n_steps; i++) {
        double pos = (static_cast<double>(i) / static_cast<double>(lat.n_steps)) * 10.0;
        int idx = static_cast<int>(pos);
        if (idx >= 10) idx = 9;
        double w = pos - static_cast<double>(idx);
        lat.zero_rates[i] = anchors[idx] + w * (anchors[idx + 1] - anchors[idx]);
        if (i < lat.n_steps) {
            lat.sigma[i] = vols[idx] + w * (vols[idx + 1] - vols[idx]);
        }
    }

    lat.calibrate();

    const int N_BONDS = 16;
    CallableBond book[N_BONDS];
    build_bond_book(book, N_BONDS);

    uint64_t digest = 0x5555555555555555ULL;
    for (int i = 0; i < N_BONDS; i++) {
        OasResult res = solve_bond_oas(lat, book[i]);
        struct {
            int32_t oas_bps_x100;
            int32_t price_x10000;
            int32_t dur_x10000;
            int32_t conv_x100;
        } rec;
        rec.oas_bps_x100 = sat_i32(res.oas_bps * 100.0 + 0.5);
        rec.price_x10000 = sat_i32(res.model_price * 10000.0 + 0.5);
        rec.dur_x10000 = sat_i32(res.oas_duration * 10000.0 + 0.5);
        rec.conv_x100 = sat_i32(res.oas_convexity * 100.0 + 0.5);
        digest = XXH64(&rec, sizeof(rec), digest);
    }

    /* Also fold calibrated median short rates */
    for (int i = 0; i < lat.n_steps; i++) {
        int32_t u_q = sat_i32(lat.u_median[i] * 1000000.0 + 0.5);
        digest = XXH64(&u_q, sizeof(u_q), digest);
    }

    return digest;
}
