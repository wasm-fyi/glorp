#ifndef MDP3_TEMPLATES_H
#define MDP3_TEMPLATES_H

#include <stdint.h>
#include <stddef.h>

#define MDP3_TEMPLATE_SEC_STATUS      30u
#define MDP3_TEMPLATE_INCR_BOOK       46u
#define MDP3_TEMPLATE_TRADE_SUMMARY   48u
#define MDP3_TEMPLATE_INST_DEF_FUT    54u

#define MDP3_BOOK_DEPTH 10
#define MDP3_MAX_INSTRUMENTS 16

typedef enum {
    MD_ACTION_NEW = 0,
    MD_ACTION_CHANGE = 1,
    MD_ACTION_DELETE = 2,
    MD_ACTION_DELETE_THRU = 3,
    MD_ACTION_DELETE_FROM = 4,
    MD_ACTION_OVERLAY = 5
} MdUpdateAction;

typedef struct {
    int64_t price_mantissa; /* PRICE9: value * 1e9 */
    int32_t size;
    int32_t order_count;
} PriceLevel;

typedef struct {
    int32_t security_id;
    int32_t contract_mult;
    int64_t min_tick;
    int64_t ref_price;
    uint32_t last_rpt_seq;
    uint8_t trading_status;
    int8_t max_depth;
    char symbol[20];
    PriceLevel bids[MDP3_BOOK_DEPTH];
    PriceLevel asks[MDP3_BOOK_DEPTH];
    PriceLevel implied_bids[2];
    PriceLevel implied_asks[2];
    uint64_t total_trade_qty;
    int64_t total_trade_notional; /* scaled by 1e-6 */
    uint32_t trade_count;
    uint32_t book_updates;
} InstrumentState;

typedef struct {
    InstrumentState insts[MDP3_MAX_INSTRUMENTS];
    uint32_t count;
    uint32_t packets_decoded;
    uint32_t messages_decoded;
    uint32_t decode_errors;
    uint32_t seq_gaps;
    uint32_t expected_pkt_seq;
    uint64_t last_sending_time;
    uint64_t order_id_checksum;
} MarketFeedState;

/* Fixed-offset SBE template descriptor for LUT-driven schema validation */
typedef struct {
    uint16_t template_id;
    uint16_t min_block_len;
    uint16_t group1_min_len;
    uint16_t group2_min_len;
} SbeTemplateDesc;

void mdp3_state_init(MarketFeedState *st);
InstrumentState *mdp3_find_or_add_inst(MarketFeedState *st, int32_t security_id);
void mdp3_apply_book_entry(
    InstrumentState *inst,
    uint8_t action,
    uint8_t entry_type,
    uint8_t level_1based,
    int64_t px,
    int32_t qty,
    int32_t num_orders,
    uint32_t rpt_seq
);

size_t mdp3_generate_packet_stream(uint8_t *buf, size_t cap, uint64_t seed, uint32_t num_packets);
int mdp3_decode_packet(MarketFeedState *st, const uint8_t *pkt, uint32_t pkt_len);

#endif
