#include "rollback.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    RollbackSummary s1 = run_rollback_match(0x4747504F303031ULL, 600, 2, 1);
    RollbackSummary s2 = run_rollback_match(0x4747504F303032ULL, 600, 3, 3);
    RollbackSummary s3 = run_rollback_match(0x4747504F303033ULL, 600, 4, 3);

    uint64_t words[15] = {
        s1.rollbacks, s1.resim_frames, s1.desyncs, s1.audit_caught, s1.final_fnv,
        s2.rollbacks, s2.resim_frames, s2.desyncs, s2.audit_caught, s2.final_fnv,
        s3.rollbacks, s3.resim_frames, s3.desyncs, s3.audit_caught, s3.final_fnv,
    };
    return XXH64(words, sizeof(words), 0x524F4C4C4241434BULL);
}
