#include "syslog_scan.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint64_t hash_slice(uint64_t h, syslog_slice_t s) {
    if (s.len == 0) return XXH64("", 0, h);
    return XXH64(s.ptr, s.len, h);
}

static const char *const VALID_LOGS[] = {
    "<34>1 2026-12-18T22:14:15.003Z mymachine.example.com su - ID47 - 'su root' failed for lonvick on /dev/pts/8",
    "<165>1 2026-12-18T22:14:15.123456-08:00 host-01.prod evntslog - ID47 "
        "[exampleSDID@32473 iut=\"3\" eventSource=\"Application\\\"Core\\\"\" eventID=\"1011\\\\42\"] "
        "[meta sequenceId=\"1\" bracket=\"a\\]b\"] BOMAn application event log entry",
    "<134>1 2026-12-18T05:22:11Z edge-gw-09 envoy 4192 REQ-991 "
        "[origin ip=\"198.51.100.7\" software=\"envoy/1.31\"] "
        "[auth@4444 user=\"alice\\\"admin\\\"\" scope=\"read\\\\write\"] upstream reset",
    "<14>1 - - kernel - - - Linux boot complete"
};

static const char *const INVALID_LOGS[] = {
    "34>1 2026-12-18T22:14:15Z h a - - - missing angle",
    "<165>2 2026-12-18T22:14:15Z h a - - - bad version",
    "<165>1 2026/12/18-bad-ts h a - - - bad ts",
    "<165>1 2026-12-18T22:14:15Z h a - - [unclosed k=\"val\" msg"
};

uint64_t benchmark(void) {
    glorp_heap_reset();
    syslog_exn_reset();

    uint64_t acc = 14695981039346656037ULL;
    syslog_msg_t msg;

    for (int round = 0; round < 32; round++) {
        for (size_t i = 0; i < sizeof(VALID_LOGS) / sizeof(VALID_LOGS[0]); i++) {
            const char *line = VALID_LOGS[i];
            int rc = syslog_parse_rfc5424(line, strlen(line), &msg);
            if (rc != 0) {
                return 0xDEAD0000ULL | (uint64_t)i;
            }
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)msg.facility << 8) | msg.severity);
            acc = hash_slice(acc, msg.timestamp);
            acc = hash_slice(acc, msg.hostname);
            acc = hash_slice(acc, msg.app_name);
            acc = hash_slice(acc, msg.procid);
            acc = hash_slice(acc, msg.msgid);
            for (size_t j = 0; j < msg.sd_count; j++) {
                acc = hash_slice(acc, msg.sd_elems[j].sd_id);
                for (size_t k = 0; k < msg.sd_elems[j].param_count; k++) {
                    acc = hash_slice(acc, msg.sd_elems[j].params[k].key);
                    acc = XXH64(msg.sd_elems[j].params[k].unescaped_val,
                                msg.sd_elems[j].params[k].val_len, acc);
                }
            }
            acc = hash_slice(acc, msg.msg);
        }

        for (size_t i = 0; i < sizeof(INVALID_LOGS) / sizeof(INVALID_LOGS[0]); i++) {
            const char *line = INVALID_LOGS[i];
            int rc = syslog_parse_rfc5424(line, strlen(line), &msg);
            if (rc != -(int)(i + 1)) {
                return 0xBEEF0000ULL | ((uint64_t)i << 8) | (uint64_t)(rc & 0xFF);
            }
            acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)rc);
        }
    }

    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)syslog_exn_fault_digest());
    return acc;
}
