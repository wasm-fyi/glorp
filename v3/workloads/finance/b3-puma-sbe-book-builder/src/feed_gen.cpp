#include "feed_gen.hpp"
#include "glorp_shim.h"

namespace b3 {

static const int64_t BASE_PRICES[NUM_INSTRUMENTS] = {
    385000, 612000, 342000, 148000,
    129000, 1285000, 54800, 11850,
};

struct ExchangeTruth {
    InstrumentBook books[NUM_INSTRUMENTS];
    uint32_t rpt_seqs[NUM_INSTRUMENTS];
    uint64_t active_oids[NUM_INSTRUMENTS][512];
    uint32_t active_cnt[NUM_INSTRUMENTS];
    uint8_t pkt_buf[2048];
    uint8_t snap_buf[65536];
    SbeSnapEntry snap_entries[MAX_ORDERS_PER_BOOK];
};

static void publishAllSnapshots(ExchangeTruth *ex, FeedHandler &handler, uint32_t seq, uint64_t now_ns) {
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        uint32_t n = ex->books[i].exportSnapshotEntries(ex->snap_entries, MAX_ORDERS_PER_BOOK);
        SbeSnapHeader sh{};
        sh.security_id = B3_SECURITY_IDS[i];
        sh.last_msg_seq_num = seq;
        sh.rpt_seq = ex->rpt_seqs[i];
        sh.tot_num_reports = NUM_INSTRUMENTS;
        sh.num_entries = n;

        SbeWriter w(ex->snap_buf, sizeof(ex->snap_buf));
        w.beginPacket(seq, 100u + static_cast<uint32_t>(i), now_ns, TemplateId::SnapshotFullRefresh, 24);
        w.writeSnapFull(sh, ex->snap_entries);
        handler.publishSnapshot(static_cast<uint32_t>(i), ex->snap_buf, w.finishPacket());
    }
}

void runExchangeFeedSimulation(FeedHandler &handler) {
    ExchangeTruth *ex = new ExchangeTruth();
    for (size_t i = 0; i < NUM_INSTRUMENTS; ++i) {
        ex->books[i].init(B3_SECURITY_IDS[i]);
        ex->rpt_seqs[i] = 0;
        ex->active_cnt[i] = 0;
    }

    uint64_t rng = 0xB3B00C20265BE0ULL;
    uint64_t next_oid = 100000ULL;
    uint64_t now_ns = 1760000000000000000ULL;
    uint32_t seq = 1;

    // 1. Seed initial 64 resting orders per instrument & publish initial snapshots
    for (size_t inst = 0; inst < NUM_INSTRUMENTS; ++inst) {
        int64_t mid = BASE_PRICES[inst];
        for (uint32_t k = 0; k < 64; ++k) {
            uint8_t side = static_cast<uint8_t>(k & 1u);
            int64_t off = 10 + static_cast<int64_t>((k / 2u) * 5u);
            int64_t px = (side == 0) ? (mid - off) : (mid + off);
            uint64_t oid = next_oid++;
            SbeIncEntry e{};
            e.security_id = B3_SECURITY_IDS[inst];
            e.order_id = oid;
            e.price_ticks = px;
            e.size = static_cast<int64_t>(100 + (glorp_splitmix64(&rng) % 900));
            e.rpt_seq = ++ex->rpt_seqs[inst];
            e.position_no = k + 1;
            e.update_action = static_cast<uint8_t>(MDUpdateAction::New);
            e.entry_type = side;
            e.flags = 0;
            ex->books[inst].applyIncremental(e);
            ex->active_oids[inst][ex->active_cnt[inst]++] = oid;
        }
    }
    publishAllSnapshots(ex, handler, 0, now_ns);
    handler.triggerSnapshotRecovery();
    // Apply initial snapshot directly via a synthetic initial gap or direct load
    for (size_t inst = 0; inst < NUM_INSTRUMENTS; ++inst) {
        uint32_t n = ex->books[inst].exportSnapshotEntries(ex->snap_entries, MAX_ORDERS_PER_BOOK);
        SbeSnapHeader sh{};
        sh.security_id = B3_SECURITY_IDS[inst];
        sh.last_msg_seq_num = 0;
        sh.rpt_seq = ex->rpt_seqs[inst];
        sh.tot_num_reports = NUM_INSTRUMENTS;
        sh.num_entries = n;
        handler.bookMut(inst).applySnapshot(sh, ex->snap_entries);
    }

    // 2. Stream 6,500 SBE IncrementalRefresh packets (with multi-entry groups, drops, duplicates & snapshot recovery)
    uint8_t delayed_pkt[2048];
    size_t delayed_len = 0;
    bool has_delayed = false;

    for (uint32_t pkt_i = 0; pkt_i < 6500; ++pkt_i) {
        now_ns += 12500ULL;
        uint16_t grp_n = static_cast<uint16_t>(1u + (glorp_splitmix64(&rng) % 4u));
        SbeWriter w(ex->pkt_buf, sizeof(ex->pkt_buf));
        w.beginPacket(seq, 1, now_ns, TemplateId::IncrementalMBO, 0);
        w.writeIncHeader(grp_n);

        for (uint16_t g = 0; g < grp_n; ++g) {
            uint64_t r = glorp_splitmix64(&rng);
            size_t inst = static_cast<size_t>(r % NUM_INSTRUMENTS);
            int64_t mid = BASE_PRICES[inst];
            uint32_t act_roll = static_cast<uint32_t>((r >> 8) % 100u);

            SbeIncEntry e{};
            e.security_id = B3_SECURITY_IDS[inst];
            e.rpt_seq = ++ex->rpt_seqs[inst];
            e.flags = 0;

            if (act_roll < 48 || ex->active_cnt[inst] < 16u) {
                // New order
                uint64_t oid = next_oid++;
                uint8_t side = static_cast<uint8_t>((r >> 16) & 1u);
                int64_t off = 5 + static_cast<int64_t>((r >> 20) % 140u);
                e.order_id = oid;
                e.price_ticks = (side == 0) ? (mid - off) : (mid + off);
                e.size = static_cast<int64_t>(100 + ((r >> 32) % 1200u));
                e.position_no = 1;
                e.update_action = static_cast<uint8_t>(MDUpdateAction::New);
                e.entry_type = side;
                if (ex->active_cnt[inst] < 512u) {
                    ex->active_oids[inst][ex->active_cnt[inst]++] = oid;
                }
            } else if (act_roll < 72) {
                // Change qty/price on existing order
                uint32_t pick = static_cast<uint32_t>((r >> 16) % ex->active_cnt[inst]);
                e.order_id = ex->active_oids[inst][pick];
                uint8_t side = static_cast<uint8_t>((r >> 24) & 1u);
                int64_t off = 5 + static_cast<int64_t>((r >> 28) % 120u);
                e.price_ticks = (side == 0) ? (mid - off) : (mid + off);
                e.size = static_cast<int64_t>(50 + ((r >> 36) % 900u));
                e.position_no = 1;
                e.update_action = static_cast<uint8_t>(MDUpdateAction::Change);
                e.entry_type = side;
            } else if (act_roll < 90) {
                // Delete existing order
                uint32_t pick = static_cast<uint32_t>((r >> 16) % ex->active_cnt[inst]);
                e.order_id = ex->active_oids[inst][pick];
                ex->active_oids[inst][pick] = ex->active_oids[inst][--ex->active_cnt[inst]];
                e.price_ticks = mid;
                e.size = 0;
                e.position_no = 1;
                e.update_action = static_cast<uint8_t>(MDUpdateAction::Delete);
                e.entry_type = 0;
            } else if (act_roll < 97) {
                // Trade execution against resting order
                uint32_t pick = static_cast<uint32_t>((r >> 16) % ex->active_cnt[inst]);
                e.order_id = ex->active_oids[inst][pick];
                e.price_ticks = mid;
                e.size = static_cast<int64_t>(50 + ((r >> 28) % 400u));
                e.position_no = 1;
                e.update_action = static_cast<uint8_t>(MDUpdateAction::Change);
                e.entry_type = static_cast<uint8_t>(MDEntryType::Trade);
            } else {
                // Top-of-book sweep DeleteThru / deep trim DeleteFrom
                e.order_id = 0;
                e.price_ticks = mid;
                e.size = 0;
                e.position_no = 2;
                e.update_action = static_cast<uint8_t>((act_roll & 1u) ? MDUpdateAction::DeleteThru : MDUpdateAction::DeleteFrom);
                e.entry_type = static_cast<uint8_t>((r >> 24) & 1u);
            }

            ex->books[inst].applyIncremental(e);
            w.writeIncEntry(e);
        }

        size_t pkt_len = w.finishPacket();

        // Periodically refresh exchange snapshot channel in Memory 1 Region B
        if ((seq % 250u) == 0u) {
            publishAllSnapshots(ex, handler, seq, now_ns);
        }

        // Inject realistic multicast drops (~every 400 packets) and Feed A/B duplicates (~every 53 packets)
        if ((seq % 400u) == 260u) {
            // Packet dropped on Feed A -> forces GapBuffering + Snapshot Recovery + Replay!
        } else if ((seq % 311u) == 10u && !has_delayed) {
            for (size_t b = 0; b < pkt_len; ++b) delayed_pkt[b] = ex->pkt_buf[b];
            delayed_len = pkt_len;
            has_delayed = true;
        } else {
            handler.onIncrementalPacket(ex->pkt_buf, pkt_len);
            if (has_delayed) {
                handler.onIncrementalPacket(delayed_pkt, delayed_len);
                has_delayed = false;
            }
            if ((seq % 53u) == 0u) {
                // Duplicate packet from redundant Feed B
                handler.onIncrementalPacket(ex->pkt_buf, pkt_len);
            }
        }
        seq++;
    }

    if (handler.state() == FeedState::GapBuffering) {
        handler.triggerSnapshotRecovery();
    }

    delete ex;
}

} // namespace b3
