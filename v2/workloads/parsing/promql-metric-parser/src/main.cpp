#include "ast.hpp"
#include "matcher.hpp"
#include "parser.hpp"
#include <stdint.h>
#include <string.h>

extern "C" {
#include "glorp_shim.h"
#include "xxhash.h"
}

using namespace promql;

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static const LabelKV kLabels0[] = {{"job", "apiserver"}, {"code", "200"}, {"method", "GET"}, {"instance", "10.0.1.1:6443"}};
static const LabelKV kLabels1[] = {{"job", "apiserver"}, {"code", "502"}, {"method", "POST"}, {"instance", "10.0.1.2:6443"}};
static const LabelKV kLabels2[] = {{"job", "gateway"}, {"code", "503"}, {"method", "GET"}, {"instance", "10.0.2.4:8080"}};
static const LabelKV kLabels3[] = {{"job", "gateway"}, {"code", "404"}, {"method", "HEAD"}, {"instance", "10.0.2.5:8080"}};
static const LabelKV kLabels4[] = {{"job", "node"}, {"device", "nvme0n1"}, {"mode", "idle"}};
static const LabelKV kLabels5[] = {{"job", "node"}, {"device", "sda1"}, {"mode", "user"}};
static const LabelKV kLabels6[] = {{"job", "checkout"}, {"le", "0.25"}, {"env", "prod"}};
static const LabelKV kLabels7[] = {{"job", "checkout"}, {"le", "1.0"}, {"env", "prod"}};
static const LabelKV kLabels8[] = {{"job", "checkout"}, {"env", "prod"}, {"namespace", "payments"}};

static const TimeSeries kSeries[] = {
    {"http_requests_total", kLabels0, 4, 1420.5},
    {"http_requests_total", kLabels1, 4, 19.25},
    {"http_requests_total", kLabels2, 4, 7.75},
    {"http_requests_total", kLabels3, 4, 83.0},
    {"node_cpu_seconds_total", kLabels4, 3, 99123.4},
    {"node_cpu_seconds_total", kLabels5, 3, 4521.8},
    {"http_request_duration_seconds_bucket", kLabels6, 3, 312.0},
    {"http_request_duration_seconds_bucket", kLabels7, 3, 498.0},
    {"kube_pod_status_ready", kLabels8, 3, 1.0},
};

static const char *const kQueries[] = {
    "rate(http_requests_total{code=~\"5..\", method!=\"HEAD\"}[5m] offset 1m)",
    "sum by (job, code) (rate(http_requests_total{job=~\"api.*|gateway\", code=~\"5..\"}[5m])) / ignoring(code) group_left(method) sum without (instance) (rate(http_requests_total[5m]))",
    "histogram_quantile(0.95, sum by (le, job) (rate(http_request_duration_seconds_bucket{env=\"prod\"}[10m])))",
    "avg_over_time(rate(http_requests_total{code=~\"5..\"}[5m])[30m:1m] @ 1700000123.5)",
    "(node_cpu_seconds_total{mode!=\"idle\"} @ start()) unless on(job) kube_pod_status_ready{namespace=\"payments\"}",
    "topk(3, sum by (job) (increase(http_requests_total{code!~\"2..\"}[1h30m] offset -5m))) > bool 0.05",
    "{__name__=~\"http_.*\", job!=\"\"}[15m:30s]",
    "clamp_min(1 - sum by (job) (rate(node_cpu_seconds_total{mode=\"idle\"}[5m])) / count by (job) (node_cpu_seconds_total), 0)",
    "job:http_requests:rate5m{env=\"prod\"} * 100 ^ 2 + 0x10",
    "# comment line\nsum(rate(http_requests_total{code=~\"[45][0-9][0-9]\"}[2m])) or vector(0)",
};

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t final_hash;
    XXH64_reset(&final_hash, 0x474c4f525050514cULL);

    const uint32_t num_queries = static_cast<uint32_t>(sizeof(kQueries) / sizeof(kQueries[0]));
    const uint32_t num_series = static_cast<uint32_t>(sizeof(kSeries) / sizeof(kSeries[0]));

    for (uint32_t round = 0; round < 24; ++round) {
        AstArena arena;
        for (uint32_t q = 0; q < num_queries; ++q) {
            const char *sql = kQueries[q];
            uint32_t len = static_cast<uint32_t>(strlen(sql));
            Parser parser(sql, len, &arena);
            Expr *ast = parser.parse();
            uint64_t h = hash_ast(ast);
            uint64_t eval_acc = 0x9e3779b97f4a7c15ULL ^ round;
            uint32_t hits = evaluate_selectors(ast, kSeries, num_series, &eval_acc);
            uint32_t nodes = parser.node_count();
            uint8_t err = parser.has_error() ? 1 : 0;

            XXH64_update(&final_hash, &h, sizeof(h));
            XXH64_update(&final_hash, &eval_acc, sizeof(eval_acc));
            XXH64_update(&final_hash, &hits, sizeof(hits));
            XXH64_update(&final_hash, &nodes, sizeof(nodes));
            XXH64_update(&final_hash, &err, 1);
        }
    }

    return XXH64_digest(&final_hash);
}
