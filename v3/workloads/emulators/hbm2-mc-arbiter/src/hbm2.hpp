#ifndef HBM2_HPP
#define HBM2_HPP

#include <stdint.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace hbm2 {

constexpr uint32_t NUM_CHANNELS = 8;
constexpr uint32_t NUM_BANKS    = 16;   // 4 bank groups x 4 banks
constexpr uint32_t QUEUE_CAP    = 64;   // 64-entry read & write queues per channel
constexpr uint32_t TRACE_LEN    = 4096; // Total memory requests across 8 channels

// HBM2 timing parameters (in controller clock cycles @ 1 GHz)
constexpr uint32_t T_RCD   = 14;
constexpr uint32_t T_RP    = 14;
constexpr uint32_t T_RAS   = 32;
constexpr uint32_t T_CAS   = 14;
constexpr uint32_t T_CWL   = 4;
constexpr uint32_t T_CCD_L = 4;
constexpr uint32_t T_CCD_S = 2;
constexpr uint32_t T_RRD_L = 6;
constexpr uint32_t T_RRD_S = 4;
constexpr uint32_t T_FAW   = 16;
constexpr uint32_t T_WTR_L = 8;
constexpr uint32_t T_WTR_S = 4;
constexpr uint32_t T_RTW   = 10;
constexpr uint32_t T_REFI  = 3900;
constexpr uint32_t T_RFC   = 160;

struct MemReq {
    uint64_t addr;
    uint32_t arrival_cycle;
    uint16_t row;
    uint8_t  channel;
    uint8_t  bank;
    uint8_t  col;
    bool     is_write;
    bool     valid;
};

struct BankState {
    uint16_t open_row;
    bool     row_open;
    uint32_t act_ready;
    uint32_t pre_ready;
    uint32_t rd_ready;
    uint32_t wr_ready;
    uint32_t ras_ready;
};

struct QueueSlot {
    MemReq   req;
    bool     occupied;
};

struct PseudoChannel {
    alignas(16) uint16_t bank_open_row[NUM_BANKS];
    alignas(16) uint8_t  bank_row_open[NUM_BANKS];
    BankState banks[NUM_BANKS];

    QueueSlot rd_q[QUEUE_CAP];
    QueueSlot wr_q[QUEUE_CAP];
    uint32_t  rd_count;
    uint32_t  wr_count;

    bool     drain_writes;
    uint32_t last_cmd_cycle;
    uint32_t last_act_cycles[4];
    uint32_t act_ring_idx;
    uint32_t next_ccd_s;
    uint32_t next_ccd_l;
    uint32_t last_bank_group;
    uint32_t rd_to_wr_ready;
    uint32_t wr_to_rd_ready;
    uint32_t next_refresh_due;
    uint32_t refresh_done_cycle;

    // Channel stats
    uint64_t reads_served;
    uint64_t writes_served;
    uint64_t row_hits;
    uint64_t row_misses;
    uint64_t row_conflicts;
    uint64_t turnarounds;
    uint64_t refreshes;
    uint64_t total_latency;
};

struct Controller {
    PseudoChannel ch[NUM_CHANNELS];
    uint32_t cycle;
    uint64_t relaxed_simd_probes;
    uint64_t tail_dispatches;
};

enum class ArbOp : uint8_t {
    StepChannel = 0,
    IssueRefresh,
    DrainWriteQueue,
    DrainReadQueue,
    Done
};

void init_controller(Controller &mc);
void generate_trace(MemReq *trace, uint32_t count);
bool enqueue_req(PseudoChannel &pc, const MemReq &req);
void run_simulation(Controller &mc, const MemReq *trace, uint32_t count);

} // namespace hbm2

#endif
