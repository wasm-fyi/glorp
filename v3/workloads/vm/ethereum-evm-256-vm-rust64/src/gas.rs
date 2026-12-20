// Cancun EVM Gas Cost Schedule (EIP-2929, EIP-1153, EIP-5656)

#[allow(dead_code)]
pub const G_ZERO: u64 = 0;
pub const G_JUMPDEST: u64 = 1;
pub const G_BASE: u64 = 2;
pub const G_VERYLOW: u64 = 3;
pub const G_LOW: u64 = 5;
pub const G_MID: u64 = 8;
pub const G_HIGH: u64 = 10;
pub const G_EXP_BASE: u64 = 10;
pub const G_EXP_BYTE: u64 = 50;
pub const G_KECCAK256: u64 = 30;
pub const G_KECCAK256_WORD: u64 = 6;
pub const G_COPY: u64 = 3;
pub const G_SLOAD_WARM: u64 = 100;
pub const G_SLOAD_COLD: u64 = 2100;
pub const G_SSTORE_SET: u64 = 20000;
pub const G_SSTORE_RESET: u64 = 2900;
pub const G_SSTORE_WARM: u64 = 100;
pub const G_TLOAD: u64 = 100;
pub const G_TSTORE: u64 = 100;
pub const G_LOG: u64 = 375;
pub const G_LOG_TOPIC: u64 = 375;
pub const G_LOG_DATA: u64 = 8;
pub const G_CREATE2: u64 = 32000;
pub const G_INITCODE_WORD: u64 = 2;
pub const G_CALL_WARM: u64 = 100;
pub const G_CALL_COLD: u64 = 2600;
pub const G_BALANCE_WARM: u64 = 100;
pub const G_BALANCE_COLD: u64 = 2600;

#[inline]
pub fn word_count(bytes: usize) -> u64 {
    ((bytes as u64) + 31) / 32
}

#[inline]
pub fn memory_gas_cost(words: u64) -> u64 {
    3u64.saturating_mul(words)
        .saturating_add(words.saturating_mul(words) / 512)
}

#[inline]
pub fn copy_gas(bytes: usize) -> u64 {
    G_COPY * word_count(bytes)
}
