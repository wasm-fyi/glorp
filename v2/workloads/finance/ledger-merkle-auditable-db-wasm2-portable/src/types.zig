pub const MAX_POSTINGS: usize = 1_048_576; // 1M+ append-only journal rows in memory64
pub const MAX_TXS: usize = 262_144; // 262,144 4-leg transactions -> 262,144 Merkle leaves
pub const TREE_HEIGHT: usize = 18; // 2^18 = 262,144
pub const NUM_ACCOUNTS: usize = 256;
pub const NUM_CURRENCIES: usize = 4;

pub const AccountClass = enum(u8) {
    asset = 0,
    liability = 1,
    equity = 2,
    revenue = 3,
    expense = 4,
};

pub const Side = enum(u8) {
    debit = 0,
    credit = 1,
};

pub const JournalPosting = extern struct {
    seq_id: u64,
    tx_id: u64,
    timestamp_ns: u64,
    prev_chain_hash: u64,
    amount_cents: i64,
    account_id: u32,
    counterparty_id: u32,
    memo_code: u32,
    currency: u8,
    side: u8,
    flags: u16,
    pad: u64,
};

comptime {
    if (@sizeOf(JournalPosting) != 64) {
        @compileError("JournalPosting must be 64 bytes");
    }
}

pub const AccountMeta = struct {
    class: AccountClass,
    currency: u8,
    debit_total: i128,
    credit_total: i128,
    posting_count: u64,
};

pub const MerkleProof = struct {
    leaf_index: u32,
    depth: u8,
    siblings: [TREE_HEIGHT][32]u8,
    directions: [TREE_HEIGHT]u8, // 0 = sibling is right, 1 = sibling is left
};
