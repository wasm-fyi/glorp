#include "ebpf_isa.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto *progs = static_cast<xdp::BpfProgram *>(glorp_calloc(xdp::MAX_PROGS, sizeof(xdp::BpfProgram)));
    auto *vm = static_cast<xdp::VmState *>(glorp_calloc(1, sizeof(xdp::VmState)));
    if (!progs || !vm) return 0;

    // 1. Assemble & statically verify all 5 eBPF XDP stages
    uint32_t num_progs = 0;
    xdp::build_xdp_programs(progs, num_progs);

    uint64_t verify_digest = glorp_fnv1a64_init();
    for (uint32_t i = 0; i < num_progs; ++i) {
        uint32_t audit_h = 0;
        if (!xdp::verify_program(progs[i], audit_h)) {
            return 0;
        }
        verify_digest = glorp_fnv1a64_u64(verify_digest, audit_h);
    }

    // Negative verifier self-test: ensure verifier rejects uninitialized R0 / write-to-R10 bytecode
    xdp::BpfProgram bad_prog{};
    bad_prog.id = 99;
    bad_prog.len = 2;
    bad_prog.insns[0] = xdp::mov64_imm(10, 42); // Illegal: R10 is read-only!
    bad_prog.insns[1] = xdp::bpf_exit();
    uint32_t bad_audit = 0;
    const uint32_t bad_rejected = xdp::verify_program(bad_prog, bad_audit) ? 0u : 1u;
    verify_digest = glorp_fnv1a64_u64(verify_digest, bad_rejected);

    vm->progs = progs;
    vm->num_progs = num_progs;

    // 2. Reset isolated pkt_mem + map_mem arenas & load PROG_ARRAY + LPM CIDR blocklist
    xdp::init_bpf_maps(vm);

    // 3. Execute 2,400-packet multi-stage XDP classification workload
    const uint64_t stream_hash = xdp::run_packet_workload(vm);

    // 4. Snapshot isolated map_mem counters and flow table digest via vendored XXH3_64bits
    uint64_t counters[xdp::CNT_COUNT];
    xdp_map_copy_out(counters, xdp::MAP_COUNTERS_BASE, sizeof(counters));

    uint64_t flow_acc[4] = { verify_digest, stream_hash, 0, 0 };
    xdp::FlowEntry batch[32];
    for (uint32_t base = 0; base < xdp::FLOW_BUCKETS; base += 32) {
        xdp_map_copy_out(batch, xdp::MAP_FLOW_BASE + base * sizeof(xdp::FlowEntry), sizeof(batch));
        for (uint32_t j = 0; j < 32; ++j) {
            if (batch[j].occupied) {
                flow_acc[2] += batch[j].pkt_count;
                flow_acc[3] ^= batch[j].key_hash + batch[j].byte_count + (static_cast<uint64_t>(batch[j].syn_count) << 32);
            }
        }
    }

    uint64_t final_buf[xdp::CNT_COUNT + 4];
    for (uint32_t i = 0; i < xdp::CNT_COUNT; ++i) final_buf[i] = counters[i];
    for (uint32_t i = 0; i < 4; ++i) final_buf[xdp::CNT_COUNT + i] = flow_acc[i];

    return XXH64(final_buf, sizeof(final_buf), 0xeb9f2026ULL);
}
