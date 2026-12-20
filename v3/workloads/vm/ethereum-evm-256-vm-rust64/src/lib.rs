#![no_std]

extern crate alloc;

mod contracts;
mod gas;
mod memory;
mod opcodes;
mod state;
mod u256;
mod vm;

use alloc::vec::Vec;
use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use contracts::{
    build_cancun_crypto_math_contract, build_child_initcode, build_create2_factory_contract,
    build_erc20_contract,
};
use state::{derive_create2_address, keccak256, Address, WorldState};
use u256::U256;
use vm::{execute_frame, CallFrame, ExecStatus};

const HEAP_SIZE: usize = 2 * 1024 * 1024;

struct ResettableBump {
    buf: UnsafeCell<[u8; HEAP_SIZE]>,
    offset: UnsafeCell<usize>,
}

unsafe impl Sync for ResettableBump {}

impl ResettableBump {
    const fn new() -> Self {
        Self {
            buf: UnsafeCell::new([0u8; HEAP_SIZE]),
            offset: UnsafeCell::new(0),
        }
    }

    unsafe fn reset(&self) {
        *self.offset.get() = 0;
    }
}

unsafe impl GlobalAlloc for ResettableBump {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(1);
        let cur = *self.offset.get();
        let aligned = (cur + align - 1) & !(align - 1);
        let next = aligned.saturating_add(layout.size());
        if next > HEAP_SIZE {
            return core::ptr::null_mut();
        }
        *self.offset.get() = next;
        (*self.buf.get()).as_mut_ptr().add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}

#[global_allocator]
static ALLOCATOR: ResettableBump = ResettableBump::new();

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[inline]
fn fnv1a64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(1099511628211);
    h
}

fn hash_bytes(mut h: u64, data: &[u8]) -> u64 {
    for &b in data {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

fn encode_erc20_transfer(from_id: u64, to_id: u64, amount: u64) -> Vec<u8> {
    let mut cd = Vec::with_capacity(100);
    cd.extend_from_slice(&1u32.to_be_bytes());
    cd.extend_from_slice(&U256::from_u64(from_id).to_be_bytes());
    cd.extend_from_slice(&U256::from_u64(to_id).to_be_bytes());
    cd.extend_from_slice(&U256::from_u64(amount).to_be_bytes());
    cd
}

fn encode_erc20_balance(id: u64) -> Vec<u8> {
    let mut cd = Vec::with_capacity(36);
    cd.extend_from_slice(&2u32.to_be_bytes());
    cd.extend_from_slice(&U256::from_u64(id).to_be_bytes());
    cd
}

fn erc20_slot(id: u64) -> U256 {
    let mut buf = [0u8; 64];
    buf[..32].copy_from_slice(&U256::from_u64(id).to_be_bytes());
    U256::from_be_bytes(&keccak256(&buf))
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        ALLOCATOR.reset();
    }

    let mut state = WorldState::new();
    let eoa: Address = [0xAA; 20];
    let erc20_addr: Address = [0x10; 20];
    let math_addr: Address = [0x20; 20];
    let factory_addr: Address = [0x30; 20];

    let erc20_code = build_erc20_contract();
    let math_code = build_cancun_crypto_math_contract();
    let child_init = build_child_initcode();
    let factory_code = build_create2_factory_contract(&child_init);

    state.set_account(eoa, U256::from_u64(1_000_000), Vec::new());
    state.set_account(erc20_addr, U256::ZERO, erc20_code.clone());
    state.set_account(math_addr, U256::ZERO, math_code.clone());
    state.set_account(factory_addr, U256::ZERO, factory_code.clone());

    // Seed initial ERC-20 balances for accounts 1..=8
    for id in 1u64..=8 {
        state.sstore(erc20_addr, erc20_slot(id), U256::from_u64(10_000 * id));
    }

    let mut h: u64 = 14695981039346656037;

    // 1. Run 24 ERC-20 transfers + balanceOf static queries (exercising Keccak256, SLOAD/SSTORE, TLOAD/TSTORE, LOG3)
    for step in 0u64..24 {
        let from = (step % 8) + 1;
        let to = ((step + 3) % 8) + 1;
        let amt = 150 + step * 13;

        state.begin_tx();
        let cd = encode_erc20_transfer(from, to, amt);
        let res = execute_frame(
            &mut state,
            &CallFrame {
                caller: eoa,
                code_addr: erc20_addr,
                storage_addr: erc20_addr,
                value: U256::ZERO,
                calldata: &cd,
                code: &erc20_code,
                gas_limit: 500_000,
                is_static: false,
                depth: 0,
            },
        );
        if res.status != ExecStatus::Success {
            return 0xDEAD_0001;
        }
        h = fnv1a64(h, res.gas_used);
        h = fnv1a64(h, res.opcodes_executed);
    }

    // Verify conservation of total token supply via balanceOf queries
    let mut supply_sum = 0u64;
    for id in 1u64..=8 {
        state.begin_tx();
        let cd = encode_erc20_balance(id);
        let res = execute_frame(
            &mut state,
            &CallFrame {
                caller: eoa,
                code_addr: erc20_addr,
                storage_addr: erc20_addr,
                value: U256::ZERO,
                calldata: &cd,
                code: &erc20_code,
                gas_limit: 100_000,
                is_static: true,
                depth: 0,
            },
        );
        if res.status != ExecStatus::Success || res.return_data.len() != 32 {
            return 0xDEAD_0002;
        }
        let bal = U256::from_be_slice(&res.return_data);
        supply_sum += bal.0[0];
        h = fnv1a64(h, bal.0[0]);
    }
    if supply_sum != 360_000 {
        return 0xDEAD_0003;
    }

    // 2. Run CREATE2 Factory deployments & sub-CALL checks (verify predicted CREATE2 address matches!)
    for i in 0u64..6 {
        state.begin_tx();
        let salt = U256::from_u64(0xCAFE_0000 + i);
        let expected_addr = derive_create2_address(&factory_addr, &salt, &child_init);

        let mut cd = Vec::with_capacity(32 + child_init.len());
        cd.extend_from_slice(&salt.to_be_bytes());
        cd.extend_from_slice(&child_init);

        let res = execute_frame(
            &mut state,
            &CallFrame {
                caller: eoa,
                code_addr: factory_addr,
                storage_addr: factory_addr,
                value: U256::ZERO,
                calldata: &cd,
                code: &factory_code,
                gas_limit: 1_000_000,
                is_static: false,
                depth: 0,
            },
        );
        if res.status != ExecStatus::Success || res.return_data.len() != 64 {
            return 0xDEAD_0004;
        }
        let deployed_slice = &res.return_data[12..32];
        if deployed_slice != expected_addr {
            return 0xDEAD_0005;
        }
        h = hash_bytes(h, &res.return_data);
        h = fnv1a64(h, res.gas_used);
    }

    // 3. Run Cancun MCOPY + SIGNEXTEND + SDIV + SAR + MULMOD contract across 32 deterministic inputs
    for round in 0u64..32 {
        state.begin_tx();
        let mut cd = [0u8; 64];
        for i in 0..64 {
            cd[i] = ((round.wrapping_mul(37).wrapping_add(i as u64 * 13)) ^ 0xA5) as u8;
        }
        let res = execute_frame(
            &mut state,
            &CallFrame {
                caller: eoa,
                code_addr: math_addr,
                storage_addr: math_addr,
                value: U256::ZERO,
                calldata: &cd,
                code: &math_code,
                gas_limit: 500_000,
                is_static: false,
                depth: 0,
            },
        );
        if res.status != ExecStatus::Success || res.return_data.len() != 32 {
            return 0xDEAD_0006;
        }
        h = hash_bytes(h, &res.return_data);
        h = fnv1a64(h, res.gas_used);
    }

    for log in &state.logs {
        h = hash_bytes(h, &log.addr);
        h = hash_bytes(h, &log.data);
        for t in &log.topics {
            h = fnv1a64(h, t.0[0]);
        }
    }
    for acc in &state.accounts {
        h = fnv1a64(h, acc.nonce);
    }
    h = fnv1a64(h, state.logs.len() as u64);
    h = fnv1a64(h, state.accounts.len() as u64);
    h
}
