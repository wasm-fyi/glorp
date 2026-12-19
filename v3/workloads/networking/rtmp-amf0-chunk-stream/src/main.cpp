#include "rtmp.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t total_digest = 0x517CC1B727220A95ULL;
    const uint64_t seeds[3] = {
        0x243F6A8885A308D3ULL,
        0x13198A2E03707344ULL,
        0xA4093822299F31D0ULL,
    };

    for (uint32_t s = 0; s < 3; s++) {
        rtmp::RtmpCorpus corpus = rtmp::build_ingest_corpus(seeds[s]);
        rtmp::RtmpSession *sess = (rtmp::RtmpSession *)glorp_malloc(sizeof(rtmp::RtmpSession));
        rtmp::session_init(sess);

        for (uint32_t i = 0; i < corpus.num_slices; i++) {
            const uint8_t *ptr = corpus.stream + corpus.slice_offsets[i];
            uint32_t slen = corpus.slice_lens[i];
            int32_t rc = rtmp_parse_record_guarded(sess, ptr, slen);
            if (rc < 0) {
                sess->recovered_errors++;
                sess->digest = glorp_fnv1a64_u64(sess->digest, uint64_t(uint32_t(rc)));
            }
        }

        uint64_t summary[6] = {
            sess->digest,
            (uint64_t(sess->chunks_parsed) << 32) | sess->msgs_completed,
            (uint64_t(sess->amf_cmds_decoded) << 32) | sess->amf_props_decoded,
            (uint64_t(sess->av_bytes_processed) << 32) | sess->recovered_errors,
            (uint64_t(sess->peer_chunk_size) << 32) | sess->window_ack_size,
            sess->bytes_received,
        };
        total_digest = XXH64(summary, sizeof(summary), total_digest ^ (s + 1));
    }

    return total_digest;
}
