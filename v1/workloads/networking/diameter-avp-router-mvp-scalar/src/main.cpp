#include "diameter.hpp"
#include "glorp_shim.h"

#include <string.h>

using namespace diameter;

// Provide C++ new/delete backed by glorp_malloc/glorp_free
void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

namespace {

constexpr const char *kRealms[6] = {
    "epc.mnc001.mcc310.3gppnetwork.org",
    "ims.mnc012.mcc262.3gppnetwork.org",
    "ocs.core.example.net",
    "pcrf.metro.example.net",
    "roaming.hub.carrier.org",
    "edge-gw.cloud.example.net",
};

constexpr const char *kPeers[6] = {
    "hss01.epc.3gppnetwork.org",
    "icscf02.ims.3gppnetwork.org",
    "ocs-primary.core.example.net",
    "pcrf-node1.metro.example.net",
    "dra-hub.carrier.org",
    "aaa-edge.cloud.example.net",
};

// Multi-return helper to exercise Wasm multivalue ABI internally
struct BatchStats {
    uint64_t hash;
    uint32_t routed_ok;
};

__attribute__((noinline))
BatchStats run_diameter_workload(DiameterRouter *router, uint8_t *in_buf, uint8_t *out_buf, size_t buf_cap) {
    AvpWriter w(in_buf, buf_cap);
    uint64_t h = glorp_fnv1a64_init();
    uint32_t routed_ok = 0;

    for (uint32_t i = 0; i < 320; i++) {
        const uint32_t realm_idx = i % 6;
        const uint32_t app_id = (i % 4 == 0) ? APP_CREDIT_CONTROL :
                                (i % 4 == 1) ? APP_3GPP_S6A :
                                (i % 4 == 2) ? APP_3GPP_RX : APP_BASE;
        const uint32_t cmd = (app_id == APP_CREDIT_CONTROL) ? CMD_CCR_CCA :
                             (app_id == APP_3GPP_S6A)       ? CMD_ULR_ULA :
                             (app_id == APP_3GPP_RX)        ? CMD_AAR_AAA : CMD_CER_CEA;
        const uint32_t in_hbh = 0x40000000u + i;
        const uint32_t e2e = 0x90000000u + (i * 17u);

        w.begin_message(FLAG_REQUEST | FLAG_PROXIABLE, cmd, app_id, in_hbh, e2e);
        w.write_avp_str(AVP_SESSION_ID, AVP_FLAG_MANDATORY, 0, "dra01.example.net;171000;42", 26);
        w.write_avp_str(AVP_ORIGIN_HOST, AVP_FLAG_MANDATORY, 0, "pgw-west01.example.net", 22);
        w.write_avp_str(AVP_ORIGIN_REALM, AVP_FLAG_MANDATORY, 0, "example.net", 11);
        if ((i % 47) != 46) {
            w.write_avp_str(AVP_DESTINATION_REALM, AVP_FLAG_MANDATORY, 0,
                            kRealms[realm_idx], strlen(kRealms[realm_idx]));
        }

        // Nested Grouped AVP: Vendor-Specific-Application-Id
        size_t g_vs = w.begin_grouped(AVP_VENDOR_SPEC_APP_ID, AVP_FLAG_MANDATORY, 0);
        w.write_avp_u32(AVP_VENDOR_ID, AVP_FLAG_MANDATORY, 0, VENDOR_3GPP);
        w.write_avp_u32(AVP_AUTH_APP_ID, AVP_FLAG_MANDATORY, 0, app_id);
        w.end_grouped(g_vs);

        // Nested Grouped AVP: Subscription-Id
        size_t g_sub = w.begin_grouped(AVP_SUBSCRIPTION_ID, AVP_FLAG_MANDATORY, 0);
        w.write_avp_u32(AVP_SUBSCRIPTION_ID_TYPE, AVP_FLAG_MANDATORY, 0, 0);
        w.write_avp_str(AVP_SUBSCRIPTION_ID_DATA, AVP_FLAG_MANDATORY, 0, "14155550199", 11);
        w.end_grouped(g_sub);

        // 2-level Nested Grouped AVP: Multiple-Services-Credit-Control -> Requested-Service-Unit
        size_t g_mscc = w.begin_grouped(AVP_MULTI_SERVICES_CC, AVP_FLAG_MANDATORY, 0);
        w.write_avp_u32(AVP_RATING_GROUP, AVP_FLAG_MANDATORY, 0, 100u + (i % 8));
        size_t g_rsu = w.begin_grouped(AVP_REQ_SERVICE_UNIT, AVP_FLAG_MANDATORY, 0);
        w.write_avp_u64(AVP_CC_TOTAL_OCTETS, AVP_FLAG_MANDATORY, 0, 1048576ULL * ((i % 7) + 1));
        w.write_avp_u32(AVP_CC_TIME, AVP_FLAG_MANDATORY, 0, 60u + (i % 30));
        w.end_grouped(g_rsu);
        w.end_grouped(g_mscc);

        // Vendor-specific signed delta AVP (tests sign-extension)
        const int32_t signed_delta = (i & 1u) ? -static_cast<int32_t>(4096 + i * 13)
                                              :  static_cast<int32_t>(8192 + i * 7);
        w.write_avp_i32(AVP_SIGNED_QUOTA_DELTA, AVP_FLAG_VENDOR | AVP_FLAG_MANDATORY,
                        VENDOR_3GPP, signed_delta);

        // Inject periodic unknown mandatory AVP (should return 5001) or routing loop (3005)
        if ((i % 53) == 52) {
            w.write_avp_u32(99999, AVP_FLAG_MANDATORY, 0, 0xCAFEBABEu);
        }
        if ((i % 61) == 60) {
            w.write_avp_str(AVP_ROUTE_RECORD, AVP_FLAG_MANDATORY, 0, "dra01.core.example.net", 22);
        } else {
            w.write_avp_str(AVP_ROUTE_RECORD, AVP_FLAG_MANDATORY, 0, "edge01.example.net", 18);
        }

        const size_t in_len = w.finish_message();

        ParsedSummary sum;
        size_t out_len = 0;
        const uint32_t rc = router->process_and_route(in_buf, in_len, out_buf, buf_cap, &out_len, &sum);
        if (rc == DIAMETER_SUCCESS) routed_ok++;

        h = glorp_fnv1a64_u64(h, rc);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(sum.avp_count) |
                                 (static_cast<uint64_t>(sum.grouped_count) << 16) |
                                 (static_cast<uint64_t>(sum.max_depth) << 32));
        h = glorp_fnv1a64_u64(h, sum.octets_sum ^ static_cast<uint64_t>(sum.signed_quota_sum));
        h = glorp_fnv1a64_u64(h, sum.route_hash_fold);

        // Every 2nd successful request, simulate peer CCA/AAA Answer back through the router
        if (rc == DIAMETER_SUCCESS && (i & 1u) == 0 && out_len >= 20) {
            // Flip R flag off in routed packet, add Result-Code 2001, correlate HBH back
            uint32_t routed_hbh = (static_cast<uint32_t>(out_buf[12]) << 24) |
                                  (static_cast<uint32_t>(out_buf[13]) << 16) |
                                  (static_cast<uint32_t>(out_buf[14]) << 8) |
                                   static_cast<uint32_t>(out_buf[15]);
            w.begin_message(FLAG_PROXIABLE, cmd, app_id, routed_hbh, e2e);
            w.write_avp_str(AVP_SESSION_ID, AVP_FLAG_MANDATORY, 0, "dra01.example.net;171000;42", 26);
            w.write_avp_u32(AVP_RESULT_CODE, AVP_FLAG_MANDATORY, 0, DIAMETER_SUCCESS);
            w.write_avp_str(AVP_ORIGIN_HOST, AVP_FLAG_MANDATORY, 0,
                            kPeers[realm_idx], strlen(kPeers[realm_idx]));
            size_t g_gsu = w.begin_grouped(AVP_GRANTED_SERVICE_UNIT, AVP_FLAG_MANDATORY, 0);
            w.write_avp_u64(AVP_CC_TOTAL_OCTETS, AVP_FLAG_MANDATORY, 0, 524288ULL);
            w.end_grouped(g_gsu);
            const size_t ans_in_len = w.finish_message();

            size_t ans_out_len = 0;
            const uint32_t ans_rc = router->process_and_route(in_buf, ans_in_len, out_buf, buf_cap, &ans_out_len, &sum);
            h = glorp_fnv1a64_u64(h, ans_rc ^ static_cast<uint64_t>(ans_out_len));
            h = glorp_fnv1a64_u64(h, sum.route_hash_fold);
        }
    }

    return {h, routed_ok};
}

} // namespace

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    auto *router = new DiameterRouter();
    router->init("dra01.core.example.net", 22);

    for (uint32_t i = 0; i < 6; i++) {
        router->add_route(APP_CREDIT_CONTROL, kRealms[i], strlen(kRealms[i]),
                          kPeers[i], strlen(kPeers[i]), static_cast<uint16_t>(10 + i), 10);
        router->add_route(APP_3GPP_S6A, kRealms[i], strlen(kRealms[i]),
                          kPeers[i], strlen(kPeers[i]), static_cast<uint16_t>(20 + i), 15);
        router->add_route(APP_3GPP_RX, kRealms[i], strlen(kRealms[i]),
                          kPeers[i], strlen(kPeers[i]), static_cast<uint16_t>(30 + i), 20);
        router->add_route(APP_BASE, kRealms[i], strlen(kRealms[i]),
                          kPeers[i], strlen(kPeers[i]), static_cast<uint16_t>(40 + i), 30);
    }

    constexpr size_t kBufCap = 2048;
    auto *in_buf = static_cast<uint8_t *>(glorp_malloc(kBufCap));
    auto *out_buf = static_cast<uint8_t *>(glorp_malloc(kBufCap));

    BatchStats stats = run_diameter_workload(router, in_buf, out_buf, kBufCap);
    return glorp_fnv1a64_u64(stats.hash, stats.routed_ok);
}
