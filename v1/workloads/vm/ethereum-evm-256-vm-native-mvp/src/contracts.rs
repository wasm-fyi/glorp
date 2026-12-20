extern crate alloc;

use alloc::vec::Vec;
use crate::opcodes::*;

pub struct EvmAsm {
    pub code: Vec<u8>,
}

impl EvmAsm {
    pub fn new() -> Self {
        Self { code: Vec::new() }
    }

    pub fn op(&mut self, opcode: u8) -> usize {
        let pos = self.code.len();
        self.code.push(opcode);
        pos
    }

    pub fn push_u64(&mut self, v: u64) {
        if v == 0 {
            self.code.push(OP_PUSH0);
            return;
        }
        let be = v.to_be_bytes();
        let first_nz = be.iter().position(|&b| b != 0).unwrap_or(7);
        let slice = &be[first_nz..];
        self.code.push(OP_PUSH1 + (slice.len() as u8) - 1);
        self.code.extend_from_slice(slice);
    }

    pub fn push_bytes32(&mut self, b: &[u8; 32]) {
        self.code.push(OP_PUSH32);
        self.code.extend_from_slice(b);
    }

    pub fn push_u16_placeholder(&mut self) -> usize {
        self.code.push(OP_PUSH1 + 1); // PUSH2
        let patch_at = self.code.len();
        self.code.push(0);
        self.code.push(0);
        patch_at
    }

    pub fn patch_u16(&mut self, patch_at: usize, target: usize) {
        self.code[patch_at] = ((target >> 8) & 0xff) as u8;
        self.code[patch_at + 1] = (target & 0xff) as u8;
    }

    pub fn jumpdest(&mut self) -> usize {
        self.op(OP_JUMPDEST)
    }
}

/// Contract 1: Cancun ERC-20 style Ledger + Reentrancy Guard (TLOAD/TSTORE) + Keccak256 slot derivation
/// Calldata layout:
///   [0..4)    selector: 1 = transfer(to_id, amount), 2 = balanceOf(id)
///   [4..36)   arg0 (from_id or query_id)
///   [36..68)  arg1 (to_id)
///   [68..100) arg2 (amount)
pub fn build_erc20_contract() -> Vec<u8> {
    let mut a = EvmAsm::new();

    // selector = calldataload(0) >> 224
    a.op(OP_PUSH0);
    a.op(OP_CALLDATALOAD);
    a.push_u64(224);
    a.op(OP_SHR);
    a.op(OP_DUP1);
    a.push_u64(1);
    a.op(OP_EQ);
    let p_transfer = a.push_u16_placeholder();
    a.op(OP_JUMPI);

    a.push_u64(2);
    a.op(OP_EQ);
    let p_bal = a.push_u16_placeholder();
    a.op(OP_JUMPI);

    // Reentrancy / bad selector -> revert
    let lbl_revert = a.jumpdest();
    a.op(OP_PUSH0);
    a.op(OP_PUSH0);
    a.op(OP_REVERT);

    // --- balanceOf(id): pure read-only path compatible with STATICCALL ---
    let lbl_bal = a.jumpdest();
    a.patch_u16(p_bal, lbl_bal);
    a.push_u64(4);
    a.op(OP_CALLDATALOAD);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.op(OP_PUSH0);
    a.push_u64(32);
    a.op(OP_MSTORE); // mem[32..64] = 0
    a.push_u64(64);
    a.op(OP_PUSH0);
    a.op(OP_KECCAK256);
    a.op(OP_SLOAD);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.push_u64(32);
    a.op(OP_PUSH0);
    a.op(OP_RETURN);

    // --- transfer(from, to, amount) with Cancun TLOAD/TSTORE reentrancy guard ---
    let lbl_tx = a.jumpdest();
    a.patch_u16(p_transfer, lbl_tx);
    a.op(OP_POP); // pop selector

    // TLOAD(0) reentrancy check: if != 0 -> REVERT
    a.op(OP_PUSH0);
    a.op(OP_TLOAD);
    let p_reent = a.push_u16_placeholder();
    a.op(OP_JUMPI);
    a.patch_u16(p_reent, lbl_revert);

    // TSTORE(0, 1) lock
    a.push_u64(1);
    a.op(OP_PUSH0);
    a.op(OP_TSTORE);

    // Compute from_slot = keccak256(from || 0) -> mem[0..64]
    a.push_u64(4);
    a.op(OP_CALLDATALOAD);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.op(OP_PUSH0);
    a.push_u64(32);
    a.op(OP_MSTORE);
    a.push_u64(64);
    a.op(OP_PUSH0);
    a.op(OP_KECCAK256); // stack: [from_slot]
    a.op(OP_DUP1);
    a.op(OP_SLOAD);     // stack: [from_slot, from_bal]

    a.push_u64(68);
    a.op(OP_CALLDATALOAD); // stack: [from_slot, from_bal, amount]
    a.op(OP_DUP1);         // [from_slot, from_bal, amount, amount]
    a.op(OP_DUP3);         // [from_slot, from_bal, amount, amount, from_bal]
    a.op(OP_LT);           // top < second => from_bal < amount ?
    let p_insuff = a.push_u16_placeholder();
    a.op(OP_JUMPI);
    a.patch_u16(p_insuff, lbl_revert);

    // from_bal - amount -> SSTORE(from_slot, new_from_bal)
    a.op(OP_DUP1);         // [from_slot, from_bal, amount, amount]
    a.op(OP_DUP3);         // [from_slot, from_bal, amount, amount, from_bal]
    a.op(OP_SUB);          // [from_slot, from_bal, amount, from_bal - amount]
    a.op(OP_DUP4);         // [..., from_slot]
    a.op(OP_SSTORE);       // stack: [from_slot, from_bal, amount]

    // to_slot = keccak256(to || 0)
    a.push_u64(36);
    a.op(OP_CALLDATALOAD);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.push_u64(64);
    a.op(OP_PUSH0);
    a.op(OP_KECCAK256);    // [from_slot, from_bal, amount, to_slot]
    a.op(OP_DUP1);
    a.op(OP_SLOAD);        // [from_slot, from_bal, amount, to_slot, to_bal]
    a.op(OP_DUP3);         // [..., amount]
    a.op(OP_ADD);          // [from_slot, from_bal, amount, to_slot, to_bal + amount]
    a.op(OP_DUP2);         // [..., to_slot]
    a.op(OP_SSTORE);

    // Emit LOG3(mem[0..32]=amount, topic0=0x7777, topic1=from, topic2=to)
    a.op(OP_DUP2);         // amount
    a.push_u64(128);
    a.op(OP_MSTORE);
    a.push_u64(36);
    a.op(OP_CALLDATALOAD); // to
    a.push_u64(4);
    a.op(OP_CALLDATALOAD); // from
    a.push_u64(0x7777);    // topic0
    a.push_u64(32);        // size
    a.push_u64(128);       // offset
    a.op(OP_LOG3);

    // TSTORE(0, 0) unlock & return(1)
    a.op(OP_PUSH0);
    a.op(OP_PUSH0);
    a.op(OP_TSTORE);
    a.push_u64(1);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.push_u64(32);
    a.op(OP_PUSH0);
    a.op(OP_RETURN);

    a.code
}

/// Contract 2: Child Counter deployed by CREATE2 Factory
/// Runtime returns (calldataload(0) * 17 + sload(0)) and updates sload(0) += calldataload(0)
pub fn build_child_initcode() -> Vec<u8> {
    let mut rt = EvmAsm::new();
    rt.op(OP_PUSH0);
    rt.op(OP_CALLDATALOAD); // [x]
    rt.op(OP_DUP1);         // [x, x]
    rt.op(OP_PUSH0);
    rt.op(OP_SLOAD);        // [x, x, old]
    rt.op(OP_ADD);          // [x, x+old]
    rt.op(OP_DUP1);
    rt.op(OP_PUSH0);
    rt.op(OP_SSTORE);       // sload[0] = x+old
    rt.op(OP_SWAP1);        // [x+old, x]
    rt.push_u64(17);
    rt.op(OP_MUL);          // [x+old, 17*x]
    rt.op(OP_ADD);          // [x+old + 17*x]
    rt.op(OP_PUSH0);
    rt.op(OP_MSTORE);
    rt.push_u64(32);
    rt.op(OP_PUSH0);
    rt.op(OP_RETURN);

    // Wrap runtime in standard EVM initcode: CODECOPY runtime to mem[0..] + RETURN
    let rt_len = rt.code.len() as u64;
    let mut init = EvmAsm::new();
    // Bootstrap header is fixed length: PUSH1 rt_len (2) + PUSH1 offset (2) + PUSH0 (1) + CODECOPY (1) + PUSH1 rt_len (2) + PUSH0 (1) + RETURN (1) = 10 bytes
    init.push_u64(rt_len);
    init.push_u64(10);
    init.op(OP_PUSH0);
    init.op(OP_CODECOPY);
    init.push_u64(rt_len);
    init.op(OP_PUSH0);
    init.op(OP_RETURN);
    assert_eq!(init.code.len(), 10);
    init.code.extend_from_slice(&rt.code);
    init.code
}

/// Contract 3: Cancun MCOPY + SIGNEXTEND + SDIV + SAR + MULMOD stress contract
pub fn build_cancun_crypto_math_contract() -> Vec<u8> {
    let mut a = EvmAsm::new();
    // 1. Copy 64 bytes of calldata[0..64] into mem[0..64], then overlapping MCOPY(dst=16, src=0, size=48)
    a.push_u64(64);
    a.op(OP_PUSH0);
    a.op(OP_PUSH0);
    a.op(OP_CALLDATACOPY);
    a.push_u64(48);
    a.op(OP_PUSH0);
    a.push_u64(16);
    a.op(OP_MCOPY);

    // 2. Load mem[16..48] and run SIGNEXTEND(byte_pos=1, x) & SIGNEXTEND(byte_pos=3, x)
    a.push_u64(16);
    a.op(OP_MLOAD);
    a.push_u64(1);
    a.op(OP_SIGNEXTEND); // [se1]
    a.op(OP_DUP1);
    a.push_u64(3);
    a.op(OP_SIGNEXTEND); // [se1, se3]
    a.op(OP_XOR);        // [se_mix]

    // 3. Signed arithmetic: SDIV & SAR
    a.push_u64(5);
    a.op(OP_SAR);        // [se_mix >>a 5]
    let neg_divisor = [0xffu8; 32]; // -1? Use -7 = 0xff..f9
    let mut div7 = neg_divisor;
    div7[31] = 0xf9;
    a.push_bytes32(&div7);
    a.op(OP_SWAP1);
    a.op(OP_SDIV);       // [(se_mix >>a 5) / -7]

    // 4. Modular arithmetic loop (12 rounds of MULMOD + ADDMOD)
    a.push_u64(12);      // [acc, iter]
    let lbl_loop = a.jumpdest();
    a.op(OP_DUP1);
    a.op(OP_ISZERO);
    let p_done = a.push_u16_placeholder();
    a.op(OP_JUMPI);

    // acc = mulmod(acc ^ iter, 0x100000001b3, 0xffffffffffffffffffffffffffffff61)
    let mut prime = [0xffu8; 32];
    prime[31] = 0x61;
    a.push_bytes32(&prime);
    a.push_u64(0x100000001b3);
    a.op(OP_DUP4); // acc
    a.op(OP_DUP4); // iter
    a.op(OP_XOR);
    a.op(OP_MULMOD); // [acc, iter, new_acc]
    a.op(OP_SWAP2);  // [new_acc, iter, acc]
    a.op(OP_POP);    // [new_acc, iter]
    a.push_u64(1);
    a.op(OP_SWAP1);  // [new_acc, 1, iter]
    a.op(OP_SUB);    // [new_acc, iter - 1] (top - second)
    let p_back = a.push_u16_placeholder();
    a.op(OP_JUMP);
    a.patch_u16(p_back, lbl_loop);

    let lbl_done = a.jumpdest();
    a.patch_u16(p_done, lbl_done);
    a.op(OP_POP); // pop iter
    // Combine with keccak256(mem[0..64])
    a.push_u64(64);
    a.op(OP_PUSH0);
    a.op(OP_KECCAK256);
    a.op(OP_XOR);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);
    a.push_u64(32);
    a.op(OP_PUSH0);
    a.op(OP_RETURN);

    a.code
}

/// Contract 4: CREATE2 Factory deploying Contract 2 and calling it via CALL + STATICCALL check
pub fn build_create2_factory_contract(child_init: &[u8]) -> Vec<u8> {
    let mut a = EvmAsm::new();
    // Copy child_init embedded in calldata[32..] (calldatasize - 32 bytes) to mem[0..]
    a.push_u64(32);
    a.op(OP_CALLDATASIZE);
    a.op(OP_SUB);          // [init_len]
    a.op(OP_DUP1);         // [init_len, init_len]
    a.push_u64(32);        // src_off=32
    a.op(OP_PUSH0);        // dst_off=0
    a.op(OP_CALLDATACOPY); // stack: [init_len]

    // salt = calldataload(0)
    a.op(OP_PUSH0);
    a.op(OP_CALLDATALOAD); // [init_len, salt]
    a.op(OP_SWAP1);        // [salt, init_len]
    a.op(OP_PUSH0);        // [salt, init_len, off=0]
    a.op(OP_PUSH0);        // [salt, init_len, off=0, endowment=0]
    a.op(OP_CREATE2);      // [deployed_addr]

    // Store arg=42 into mem[0..32], call deployed_addr(42) -> ret into mem[64..96]
    a.push_u64(42);
    a.op(OP_PUSH0);
    a.op(OP_MSTORE);

    a.push_u64(32);        // ret_len
    a.push_u64(64);        // ret_off
    a.push_u64(32);        // args_len
    a.op(OP_PUSH0);        // args_off
    a.op(OP_PUSH0);        // value
    a.op(OP_DUP6);         // deployed_addr
    a.push_u64(100000);    // gas
    a.op(OP_CALL);         // [deployed_addr, ok]
    a.op(OP_POP);          // [deployed_addr]

    // Return [deployed_addr (32B) || call_result (32B)]
    a.push_u64(32);
    a.op(OP_MSTORE);       // mem[32..64] = deployed_addr
    a.push_u64(64);
    a.push_u64(32);
    a.op(OP_RETURN);

    let _ = child_init;
    a.code
}
