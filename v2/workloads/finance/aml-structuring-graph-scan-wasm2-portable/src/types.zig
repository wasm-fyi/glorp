pub const NUM_ACCOUNTS: usize = 65_536;
pub const MAX_EDGES: usize = 400_000;

/// Regulatory Cash Transaction Report (CTR) threshold in cents ($10,000.00)
pub const CTR_THRESHOLD_CENTS: i64 = 1_000_000;
/// Sub-threshold structuring lower bound ($8,500.00)
pub const SMURF_LOW_CENTS: i64 = 850_000;
/// Structuring window: 24 hours (in seconds)
pub const WINDOW_24H_SEC: u32 = 86_400;
/// Causal layering window: 48 hours (in seconds)
pub const WINDOW_48H_SEC: u32 = 172_800;

pub const Channel = enum(u8) {
    wire = 0,
    ach = 1,
    cash_branch = 2,
    crypto_offramp = 3,
};

pub const RawTx = struct {
    src: u32,
    dst: u32,
    ts: u32,
    flags: u32,
    amount: i64,
};

pub const CsrEdge = struct {
    neighbor: u32,
    ts: u32,
    tx_id: u32,
    flags: u32,
    amount: i64,
};

pub const AccountRisk = struct {
    smurf_in: u32,
    smurf_out: u32,
    gather_scatter: u32,
    peel_chain: u32,
    cycle_hits: u32,
    total_score: u64,
    volume_cents: i64,
};

pub const AlertSummary = struct {
    smurf_in_alerts: u64,
    smurf_out_alerts: u64,
    gather_scatter_alerts: u64,
    peel_chains_detected: u64,
    max_peel_hops: u32,
    cycles_detected: u64,
    flagged_accounts: u64,
    top_risk_hash: u64,
};
