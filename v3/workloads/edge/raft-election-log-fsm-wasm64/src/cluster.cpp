#include "cluster.hpp"

namespace raft {

Cluster::Cluster()
    : num_nodes_(0),
      tick_(0),
      net_(),
      term_leader_(nullptr),
      ledger_(nullptr),
      ledger_present_(nullptr),
      safety_violations_(0) {}

bool Cluster::init(uint32_t num_nodes,
                   uint64_t seed,
                   const RaftConfig& raft_cfg,
                   const NetworkConfig& net_cfg) {
    if (num_nodes == 0 || num_nodes > MAX_NODES) return false;
    num_nodes_ = num_nodes;
    tick_ = 0;
    safety_violations_ = 0;

    if (!net_.init(num_nodes, seed ^ 0xA5A5A5A55A5A5A5AULL, net_cfg)) {
        return false;
    }

    term_leader_ = static_cast<int32_t*>(glorp_malloc(MAX_TRACKED_TERMS * sizeof(int32_t)));
    ledger_ = static_cast<LogEntry*>(glorp_calloc(MAX_LEDGER_ENTRIES, sizeof(LogEntry)));
    ledger_present_ = static_cast<uint8_t*>(glorp_calloc(MAX_LEDGER_ENTRIES, sizeof(uint8_t)));
    if (!term_leader_ || !ledger_ || !ledger_present_) {
        return false;
    }
    for (uint32_t i = 0; i < MAX_TRACKED_TERMS; ++i) {
        term_leader_[i] = -1;
    }

    for (uint32_t i = 0; i < num_nodes; ++i) {
        if (!nodes_[i].init(i, num_nodes, seed, raft_cfg, &Cluster::on_node_apply, this)) {
            return false;
        }
    }
    return true;
}

void Cluster::on_node_apply(void* ctx, uint32_t node_id, const LogEntry& entry) {
    static_cast<Cluster*>(ctx)->record_applied_entry(node_id, entry);
}

void Cluster::record_applied_entry(uint32_t node_id, const LogEntry& entry) {
    (void)node_id;
    if (entry.index == 0 || entry.index >= MAX_LEDGER_ENTRIES) {
        return;
    }
    if (!ledger_present_[entry.index]) {
        ledger_[entry.index] = entry;
        ledger_present_[entry.index] = 1;
    } else if (!ledger_[entry.index].payload_equals(entry)) {
        ++safety_violations_;
    }
}

void Cluster::verify_election_safety() {
    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (!nodes_[i].alive() || nodes_[i].role() != Role::Leader) continue;
        uint32_t t = nodes_[i].current_term();
        if (t < MAX_TRACKED_TERMS) {
            if (term_leader_[t] == -1) {
                term_leader_[t] = static_cast<int32_t>(i);
            } else if (term_leader_[t] != static_cast<int32_t>(i)) {
                ++safety_violations_;
            }
        }
    }
}

void Cluster::verify_log_matching() {
    for (uint32_t a = 0; a < num_nodes_; ++a) {
        if (!nodes_[a].alive()) continue;
        const LogRing& la = nodes_[a].log();
        for (uint32_t b = a + 1u; b < num_nodes_; ++b) {
            if (!nodes_[b].alive()) continue;
            const LogRing& lb = nodes_[b].log();

            if (la.base_index() == lb.base_index() && la.base_term() == lb.base_term()) {
                if (la.base_hash() != lb.base_hash()) {
                    ++safety_violations_;
                }
            }

            uint32_t lo = (la.base_index() > lb.base_index()) ? la.base_index() : lb.base_index();
            uint32_t hi = (la.last_index() < lb.last_index()) ? la.last_index() : lb.last_index();
            if (hi <= lo) continue;

            uint32_t match_hi = 0;
            for (uint32_t idx = hi; idx > lo; --idx) {
                uint32_t ta = 0, tb = 0;
                if (la.term_at(idx, ta) && lb.term_at(idx, tb) && ta == tb) {
                    match_hi = idx;
                    break;
                }
            }
            if (match_hi == 0) continue;

            for (uint32_t idx = lo + 1u; idx <= match_hi; ++idx) {
                const LogEntry* ea = la.entry_at(idx);
                const LogEntry* eb = lb.entry_at(idx);
                if (!ea || !eb || !ea->payload_equals(*eb)) {
                    ++safety_violations_;
                    break;
                }
            }
        }
    }
}

void Cluster::step_one_tick() {
    ++tick_;

    NetEvent ev;
    while (net_.pop_ready(tick_, ev)) {
        if (ev.to < num_nodes_) {
            nodes_[ev.to].handle_message(tick_, ev.from, ev.msg, net_);
        }
        Network::release_message(ev.msg);
    }

    for (uint32_t i = 0; i < num_nodes_; ++i) {
        nodes_[i].tick(tick_, net_);
    }

    verify_election_safety();
    if ((tick_ & 31u) == 0) {
        verify_log_matching();
    }
}

void Cluster::step_ticks(uint32_t count) {
    for (uint32_t i = 0; i < count; ++i) {
        step_one_tick();
    }
}

int32_t Cluster::find_leader_in_partition(const uint8_t* groups, uint8_t target_group) const {
    int32_t best = -1;
    uint32_t best_term = 0;
    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (!nodes_[i].alive() || nodes_[i].role() != Role::Leader) continue;
        if (groups && groups[i] != target_group) continue;
        if (best < 0 || nodes_[i].current_term() > best_term) {
            best = static_cast<int32_t>(i);
            best_term = nodes_[i].current_term();
        }
    }
    return best;
}

int32_t Cluster::find_highest_term_leader() const {
    return find_leader_in_partition(nullptr, 0);
}

bool Cluster::submit_client_op(uint32_t target_node, SplitMix64& client_rng, uint32_t keyspace, uint16_t seq) {
    if (target_node >= num_nodes_) return false;
    RaftNode& n = nodes_[target_node];
    if (!n.alive() || n.role() != Role::Leader) return false;

    uint32_t key = 1u + client_rng.range(keyspace);
    uint32_t roll = client_rng.range(100u);

    OpKind op = OpKind::OP_PUT;
    int64_t val = 0;
    int64_t expected_val = 0;

    if (roll < 42u) {
        op = OpKind::OP_PUT;
        val = static_cast<int64_t>(client_rng.range(100000u)) - 50000;
    } else if (roll < 72u) {
        op = OpKind::OP_ADD;
        val = static_cast<int64_t>(client_rng.range(201u)) - 100;
    } else if (roll < 90u) {
        op = OpKind::OP_CAS;
        int64_t cur = 0;
        uint32_t ver = 0;
        bool exists = n.fsm().get(key, cur, ver);
        if (exists && (client_rng.next_u32() & 1u)) {
            expected_val = cur;
        } else {
            expected_val = cur + 7;
        }
        val = static_cast<int64_t>(client_rng.range(50000u));
    } else {
        op = OpKind::OP_DEL;
    }

    return n.propose(tick_, op, key, val, expected_val, seq, net_);
}

bool Cluster::check_all_live_converged(uint32_t& out_converged,
                                       uint64_t& out_digest,
                                       uint64_t& out_log_hash) const {
    out_converged = 0;
    out_digest = 0;
    out_log_hash = 0;

    int32_t ref = -1;
    uint32_t live_total = 0;
    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (!nodes_[i].alive()) continue;
        ++live_total;
        if (ref < 0) ref = static_cast<int32_t>(i);
    }
    if (ref < 0) return false;

    const RaftNode& r = nodes_[ref];
    uint32_t ref_commit = r.commit_index();
    uint32_t ref_applied = r.last_applied();
    uint64_t ref_digest = r.fsm().state_digest();
    uint64_t ref_hash = r.log().hash_at(ref_commit);

    out_digest = ref_digest;
    out_log_hash = ref_hash;

    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (!nodes_[i].alive()) continue;
        const RaftNode& n = nodes_[i];
        if (n.commit_index() == ref_commit &&
            n.last_applied() == ref_applied &&
            n.last_applied() == n.commit_index() &&
            n.fsm().state_digest() == ref_digest &&
            n.log().hash_at(n.commit_index()) == ref_hash) {
            ++out_converged;
        }
    }
    return out_converged == live_total;
}

ScenarioSummary Cluster::build_summary(uint32_t scenario_id) const {
    ScenarioSummary s;
    memset(&s, 0, sizeof(s));
    s.scenario_id = scenario_id;
    s.num_nodes = num_nodes_;
    s.safety_violations = safety_violations_;
    s.packets_sent = net_.packets_sent();
    s.packets_delivered = net_.packets_delivered();
    s.packets_dropped_loss = net_.packets_dropped_loss();
    s.packets_dropped_partition = net_.packets_dropped_partition();

    for (uint32_t i = 0; i < num_nodes_; ++i) {
        const RaftNode& n = nodes_[i];
        const NodeStats& st = n.stats();
        if (n.current_term() > s.final_term) s.final_term = n.current_term();
        if (n.commit_index() > s.final_commit_index) s.final_commit_index = n.commit_index();
        s.elections_started += st.elections_started;
        s.leaders_elected += st.leaders_elected;
        s.conflict_rollbacks += st.conflict_rollbacks;
        s.fast_rollbacks += st.fast_rollbacks;
        s.entries_truncated += st.entries_truncated;
        s.snapshots_taken += st.snapshots_taken;
        s.snapshots_installed += st.snapshots_installed;
        s.safety_violations += st.hash_mismatches + st.snapshot_corruptions;
    }

    uint32_t converged = 0;
    uint64_t digest = 0;
    uint64_t log_hash = 0;
    check_all_live_converged(converged, digest, log_hash);
    s.converged_nodes = converged;
    s.final_kv_digest = digest;
    s.final_log_hash = log_hash;

    for (uint32_t i = 0; i < num_nodes_; ++i) {
        if (nodes_[i].alive()) {
            s.total_applied_ops = nodes_[i].fsm().applied_ops();
            s.total_cas_successes = nodes_[i].fsm().cas_successes();
            break;
        }
    }
    return s;
}

// ---------------------------------------------------------------------------
// Scenario 1: 5-node cluster normal election + high-throughput PUT/ADD/CAS/DEL
//             workload + log compaction snapshots
// ---------------------------------------------------------------------------
ScenarioSummary run_scenario_1_normal_and_compaction(uint64_t seed) {
    Cluster c;
    RaftConfig rcfg;
    rcfg.election_min_ticks = 140;
    rcfg.election_max_ticks = 260;
    rcfg.heartbeat_ticks = 30;
    rcfg.inflight_timeout_ticks = 35;
    rcfg.snapshot_threshold = 72;
    rcfg.log_capacity = 512;

    NetworkConfig ncfg;
    ncfg.min_delay = 2;
    ncfg.max_delay = 8;
    ncfg.drop_permille = 0;
    ncfg.reorder_permille = 50;
    ncfg.reorder_extra_delay = 14;

    c.init(5, seed, rcfg, ncfg);
    SplitMix64 client_rng(seed ^ 0x1111111111111111ULL);

    uint16_t seq = 1;
    uint32_t submitted = 0;
    const uint32_t target_ops = 680;

    for (uint32_t step = 0; step < 12000 && submitted < target_ops; ++step) {
        c.step_one_tick();
        if ((step % 10u) == 0) {
            int32_t ldr = c.find_highest_term_leader();
            if (ldr >= 0) {
                if (c.submit_client_op(static_cast<uint32_t>(ldr), client_rng, 128, seq++)) {
                    ++submitted;
                }
            }
        }
    }

    // Stabilization phase so all 5 nodes replicate, commit, apply, and compact
    c.step_ticks(900);
    c.verify_log_matching();
    return c.build_summary(1);
}

// ---------------------------------------------------------------------------
// Scenario 2: 5-node cluster repeated leader crashes & restarts during active
//             client writes + failover recovery (including double-node crash)
// ---------------------------------------------------------------------------
ScenarioSummary run_scenario_2_leader_failover_crashes(uint64_t seed) {
    Cluster c;
    RaftConfig rcfg;
    rcfg.election_min_ticks = 130;
    rcfg.election_max_ticks = 240;
    rcfg.heartbeat_ticks = 28;
    rcfg.inflight_timeout_ticks = 35;
    rcfg.snapshot_threshold = 80;
    rcfg.log_capacity = 512;

    NetworkConfig ncfg;
    ncfg.min_delay = 2;
    ncfg.max_delay = 9;
    ncfg.drop_permille = 15;
    ncfg.reorder_permille = 70;
    ncfg.reorder_extra_delay = 18;

    c.init(5, seed, rcfg, ncfg);
    SplitMix64 client_rng(seed ^ 0x2222222222222222ULL);

    uint16_t seq = 1;
    int32_t crashed_a = -1;
    int32_t crashed_b = -1;
    uint64_t restart_a_at = 0;
    uint64_t restart_b_at = 0;
    uint32_t crash_rounds = 0;
    uint64_t next_crash_at = 950;

    for (uint32_t step = 0; step < 11500; ++step) {
        c.step_one_tick();

        if (crashed_a >= 0 && c.now() >= restart_a_at) {
            c.node(static_cast<uint32_t>(crashed_a)).restart(c.now());
            crashed_a = -1;
        }
        if (crashed_b >= 0 && c.now() >= restart_b_at) {
            c.node(static_cast<uint32_t>(crashed_b)).restart(c.now());
            crashed_b = -1;
        }

        if (crash_rounds < 5 && crashed_a < 0 && c.now() >= next_crash_at) {
            int32_t ldr = c.find_highest_term_leader();
            if (ldr >= 0) {
                c.node(static_cast<uint32_t>(ldr)).crash();
                crashed_a = ldr;
                restart_a_at = c.now() + 750;
                // On round 2, also crash a second node simultaneously to test 3/5 quorum
                if (crash_rounds == 2) {
                    int32_t other = (ldr + 2) % 5;
                    c.node(static_cast<uint32_t>(other)).crash();
                    crashed_b = other;
                    restart_b_at = c.now() + 550;
                }
                ++crash_rounds;
                next_crash_at = c.now() + 1700;
            }
        }

        if ((step % 14u) == 0) {
            int32_t ldr = c.find_highest_term_leader();
            if (ldr >= 0) {
                c.submit_client_op(static_cast<uint32_t>(ldr), client_rng, 112, seq++);
            }
        }
    }

    if (crashed_a >= 0) c.node(static_cast<uint32_t>(crashed_a)).restart(c.now());
    if (crashed_b >= 0) c.node(static_cast<uint32_t>(crashed_b)).restart(c.now());

    // Final stabilization with clean delivery to guarantee full convergence
    NetworkConfig clean = ncfg;
    clean.drop_permille = 0;
    c.net().set_config(clean);
    c.step_ticks(1200);
    c.verify_log_matching();
    return c.build_summary(2);
}

// ---------------------------------------------------------------------------
// Scenario 3: 7-node cluster split-brain network partition (3 vs 4, then 2 vs 5
//             with majority failover), stale minority leader appending
//             uncommitted entries while majority elects new leaders & commits,
//             then partition heal forcing AppendEntries fast conflict rollback
//             and log truncation on the stale minority
// ---------------------------------------------------------------------------
ScenarioSummary run_scenario_3_split_brain_rollback(uint64_t seed) {
    Cluster c;
    RaftConfig rcfg;
    rcfg.election_min_ticks = 140;
    rcfg.election_max_ticks = 260;
    rcfg.heartbeat_ticks = 30;
    rcfg.inflight_timeout_ticks = 35;
    rcfg.snapshot_threshold = 600;
    rcfg.snapshot_trailing = 24;
    rcfg.log_capacity = 1024;

    NetworkConfig ncfg;
    ncfg.min_delay = 2;
    ncfg.max_delay = 9;
    ncfg.drop_permille = 0;
    ncfg.reorder_permille = 60;
    ncfg.reorder_extra_delay = 16;

    c.init(7, seed, rcfg, ncfg);
    SplitMix64 client_rng(seed ^ 0x3333333333333333ULL);
    uint16_t seq = 1;

    // Phase 1: Initial election + baseline commits across all 7 nodes
    for (uint32_t step = 0; step < 1500; ++step) {
        c.step_one_tick();
        if ((step % 16u) == 0) {
            int32_t ldr = c.find_highest_term_leader();
            if (ldr >= 0) {
                c.submit_client_op(static_cast<uint32_t>(ldr), client_rng, 128, seq++);
            }
        }
    }
    c.step_ticks(300);

    // Round 0: 3-node minority (with stale leader) vs 4-node majority
    // Round 1: 2-node minority (with stale leader) vs 5-node majority (+ majority leader failover)
    for (uint32_t round = 0; round < 2; ++round) {
        int32_t stale_ldr = c.find_highest_term_leader();
        if (stale_ldr < 0) {
            c.step_ticks(500);
            stale_ldr = c.find_highest_term_leader();
        }
        uint32_t minor_a = (stale_ldr >= 0) ? static_cast<uint32_t>(stale_ldr) : 0u;
        uint32_t minor_b = (minor_a + 1u + round) % 7u;
        uint32_t minor_c = (minor_a + 3u + round) % 7u;
        if (minor_c == minor_b) minor_c = (minor_b + 1u) % 7u;

        uint8_t groups[MAX_NODES];
        for (uint32_t i = 0; i < 7; ++i) groups[i] = 1;
        groups[minor_a] = 0;
        groups[minor_b] = 0;
        if (round == 0) {
            groups[minor_c] = 0;
        }
        c.net().set_partition_groups(groups);

        int32_t crashed_maj = -1;
        uint64_t restart_maj_at = 0;

        for (uint32_t step = 0; step < 2600; ++step) {
            c.step_one_tick();

            if (crashed_maj >= 0 && c.now() >= restart_maj_at) {
                c.node(static_cast<uint32_t>(crashed_maj)).restart(c.now());
                crashed_maj = -1;
            }

            // On round 1 (5-node majority), crash the first majority leader mid-partition so
            // the remaining 4 majority nodes elect a higher-term leader whose next_index for
            // the minority is well past the divergence point, triggering fast conflict rollback!
            if (round == 1 && step == 1300 && crashed_maj < 0) {
                int32_t maj_ldr = c.find_leader_in_partition(groups, 1);
                if (maj_ldr >= 0) {
                    c.node(static_cast<uint32_t>(maj_ldr)).crash();
                    crashed_maj = maj_ldr;
                    restart_maj_at = c.now() + 700;
                }
            }

            // Stale minority leader accepts writes that replicate within minority but NEVER commit!
            if ((step % 22u) == 0 && step < 1200) {
                c.submit_client_op(minor_a, client_rng, 128, seq++);
            }
            // Meanwhile majority elects new leader(s) in higher term(s) and commits real writes!
            if ((step % 18u) == 0) {
                int32_t maj_ldr = c.find_leader_in_partition(groups, 1);
                if (maj_ldr >= 0) {
                    c.submit_client_op(static_cast<uint32_t>(maj_ldr), client_rng, 128, seq++);
                }
            }
        }

        if (crashed_maj >= 0) {
            c.node(static_cast<uint32_t>(crashed_maj)).restart(c.now());
        }

        // Heal partition: minority must step down, fast-rollback, truncate divergent entries, and converge!
        c.net().heal_all();
        for (uint32_t step = 0; step < 1500; ++step) {
            c.step_one_tick();
            if ((step % 24u) == 0 && step < 800) {
                int32_t ldr = c.find_highest_term_leader();
                if (ldr >= 0) {
                    c.submit_client_op(static_cast<uint32_t>(ldr), client_rng, 128, seq++);
                }
            }
        }
        c.verify_log_matching();
    }

    c.step_ticks(800);
    c.verify_log_matching();
    return c.build_summary(3);
}

// ---------------------------------------------------------------------------
// Scenario 4: 5-node lossy/reordered edge network (~12% packet drop, jittered
//             delays) + lagging crashed nodes catching up via InstallSnapshot
// ---------------------------------------------------------------------------
ScenarioSummary run_scenario_4_lossy_network_snapshot(uint64_t seed) {
    Cluster c;
    RaftConfig rcfg;
    rcfg.election_min_ticks = 180;
    rcfg.election_max_ticks = 340;
    rcfg.heartbeat_ticks = 35;
    rcfg.inflight_timeout_ticks = 50;
    rcfg.snapshot_threshold = 64;
    rcfg.log_capacity = 512;

    NetworkConfig lossy;
    lossy.min_delay = 3;
    lossy.max_delay = 24;
    lossy.drop_permille = 120;  // 12% packet loss
    lossy.reorder_permille = 240;
    lossy.reorder_extra_delay = 36;

    c.init(5, seed, rcfg, lossy);
    SplitMix64 client_rng(seed ^ 0x4444444444444444ULL);
    uint16_t seq = 1;

    // Phase 1: Initial election & baseline ops under lossy network
    for (uint32_t step = 0; step < 1400; ++step) {
        c.step_one_tick();
        if ((step % 18u) == 0) {
            int32_t ldr = c.find_highest_term_leader();
            if (ldr >= 0) {
                c.submit_client_op(static_cast<uint32_t>(ldr), client_rng, 120, seq++);
            }
        }
    }

    // Two lagging-node catch-up cycles forcing InstallSnapshot under packet loss
    for (uint32_t cycle = 0; cycle < 2; ++cycle) {
        int32_t ldr = c.find_highest_term_leader();
        uint32_t victim = (ldr >= 0) ? ((static_cast<uint32_t>(ldr) + 1u + cycle) % 5u) : cycle;
        c.node(victim).crash();

        // Advance remaining 4 nodes by > 160 committed entries so leader compacts past victim's log
        for (uint32_t step = 0; step < 4200; ++step) {
            c.step_one_tick();
            if ((step % 16u) == 0) {
                int32_t cur_ldr = c.find_highest_term_leader();
                if (cur_ldr >= 0) {
                    c.submit_client_op(static_cast<uint32_t>(cur_ldr), client_rng, 120, seq++);
                }
            }
        }

        // Restart lagging victim under ongoing 12% packet loss -> triggers InstallSnapshot + tail sync
        c.node(victim).restart(c.now());
        for (uint32_t step = 0; step < 1600; ++step) {
            c.step_one_tick();
            if ((step % 28u) == 0 && step < 900) {
                int32_t cur_ldr = c.find_highest_term_leader();
                if (cur_ldr >= 0) {
                    c.submit_client_op(static_cast<uint32_t>(cur_ldr), client_rng, 120, seq++);
                }
            }
        }
    }

    // Final stabilization pass (lower loss at end to guarantee deterministic full 5-node convergence)
    NetworkConfig settle = lossy;
    settle.drop_permille = 0;
    settle.reorder_permille = 50;
    c.net().set_config(settle);
    c.step_ticks(1400);
    c.verify_log_matching();
    return c.build_summary(4);
}

}  // namespace raft
