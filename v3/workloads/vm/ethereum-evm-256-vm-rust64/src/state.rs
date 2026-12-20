extern crate alloc;

use alloc::vec::Vec;
use sha3::{Digest, Keccak256};
use crate::u256::U256;

pub type Address = [u8; 20];

pub fn keccak256(data: &[u8]) -> [u8; 32] {
    let mut hasher = Keccak256::new();
    hasher.update(data);
    let res = hasher.finalize();
    let mut out = [0u8; 32];
    out.copy_from_slice(&res);
    out
}

pub fn derive_create2_address(sender: &Address, salt: &U256, init_code: &[u8]) -> Address {
    let init_hash = keccak256(init_code);
    let mut buf = [0u8; 1 + 20 + 32 + 32];
    buf[0] = 0xff;
    buf[1..21].copy_from_slice(sender);
    buf[21..53].copy_from_slice(&salt.to_be_bytes());
    buf[53..85].copy_from_slice(&init_hash);
    let h = keccak256(&buf);
    let mut addr = [0u8; 20];
    addr.copy_from_slice(&h[12..32]);
    addr
}

#[derive(Clone)]
pub struct StorageEntry {
    pub addr: Address,
    pub key: U256,
    pub val: U256,
    pub original: U256,
}

#[derive(Clone)]
pub struct Account {
    pub addr: Address,
    pub balance: U256,
    pub nonce: u64,
    pub code: Vec<u8>,
}

#[derive(Clone)]
pub struct LogEntry {
    pub addr: Address,
    pub topics: Vec<U256>,
    pub data: Vec<u8>,
}

#[derive(Clone)]
pub struct WorldState {
    pub accounts: Vec<Account>,
    pub storage: Vec<StorageEntry>,
    pub transient: Vec<(Address, U256, U256)>,
    pub warm_addrs: Vec<Address>,
    pub warm_slots: Vec<(Address, U256)>,
    pub logs: Vec<LogEntry>,
    pub gas_refund: i64,
}

impl WorldState {
    pub fn new() -> Self {
        Self {
            accounts: Vec::new(),
            storage: Vec::new(),
            transient: Vec::new(),
            warm_addrs: Vec::new(),
            warm_slots: Vec::new(),
            logs: Vec::new(),
            gas_refund: 0,
        }
    }

    pub fn begin_tx(&mut self) {
        self.transient.clear();
        self.warm_addrs.clear();
        self.warm_slots.clear();
        self.gas_refund = 0;
        for s in &mut self.storage {
            s.original = s.val;
        }
    }

    pub fn set_account(&mut self, addr: Address, balance: U256, code: Vec<u8>) {
        if let Some(acc) = self.accounts.iter_mut().find(|a| a.addr == addr) {
            acc.balance = balance;
            acc.code = code;
        } else {
            self.accounts.push(Account {
                addr,
                balance,
                nonce: 1,
                code,
            });
        }
    }

    pub fn get_code(&self, addr: &Address) -> &[u8] {
        self.accounts
            .iter()
            .find(|a| &a.addr == addr)
            .map(|a| a.code.as_slice())
            .unwrap_or(&[])
    }

    pub fn get_balance(&self, addr: &Address) -> U256 {
        self.accounts
            .iter()
            .find(|a| &a.addr == addr)
            .map(|a| a.balance)
            .unwrap_or(U256::ZERO)
    }

    pub fn touch_addr(&mut self, addr: Address) -> bool {
        if self.warm_addrs.iter().any(|a| *a == addr) {
            true
        } else {
            self.warm_addrs.push(addr);
            false
        }
    }

    pub fn touch_slot(&mut self, addr: Address, key: U256) -> bool {
        if self.warm_slots.iter().any(|(a, k)| *a == addr && *k == key) {
            true
        } else {
            self.warm_slots.push((addr, key));
            false
        }
    }

    pub fn sload(&self, addr: &Address, key: &U256) -> (U256, U256) {
        for s in &self.storage {
            if &s.addr == addr && &s.key == key {
                return (s.val, s.original);
            }
        }
        (U256::ZERO, U256::ZERO)
    }

    pub fn sstore(&mut self, addr: Address, key: U256, val: U256) {
        for s in &mut self.storage {
            if s.addr == addr && s.key == key {
                s.val = val;
                return;
            }
        }
        self.storage.push(StorageEntry {
            addr,
            key,
            val,
            original: U256::ZERO,
        });
    }

    pub fn tload(&self, addr: &Address, key: &U256) -> U256 {
        for (a, k, v) in &self.transient {
            if a == addr && k == key {
                return *v;
            }
        }
        U256::ZERO
    }

    pub fn tstore(&mut self, addr: Address, key: U256, val: U256) {
        for (a, k, v) in &mut self.transient {
            if *a == addr && *k == key {
                *v = val;
                return;
            }
        }
        self.transient.push((addr, key, val));
    }
}
