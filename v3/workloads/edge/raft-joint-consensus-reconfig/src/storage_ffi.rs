use crc32fast::Hasher as Crc32;

#[link(wasm_import_module = "raft_store")]
extern "C" {
    fn rs_reset();
    fn rs_guard_term(node: i32, new_term: i64) -> i32;
    fn rs_wal_append(
        node: i32,
        log_idx: i64,
        term: i64,
        crc: i32,
        src_ptr: *const u8,
        len: i32,
    ) -> i32;
    fn rs_wal_find_slot(node: i32, log_idx: i64) -> i32;
    fn rs_wal_read(
        node: i32,
        log_idx: i64,
        dst_ptr: *mut u8,
        max_len: i32,
        out_crc_ptr: *mut u32,
    ) -> i32;
    fn rs_guard_crc(node: i32, log_idx: i64, expected: i32, actual: i32) -> i32;
    fn rs_wal_clear_node(node: i32, base_index: i64);
    fn rs_snap_write_chunk(
        node: i32,
        chunk_idx: i32,
        src_ptr: *const u8,
        len: i32,
        crc: i32,
    ) -> i32;
    fn rs_snap_set_meta(
        node: i32,
        last_idx: i64,
        last_term: i64,
        chunk_cnt: i32,
        total_bytes: i32,
    );
    fn rs_snap_read_chunk(
        node: i32,
        chunk_idx: i32,
        dst_ptr: *mut u8,
        out_crc_ptr: *mut u32,
    ) -> i32;
    fn rs_snap_chain_digest(node: i32) -> i64;
    fn rs_stats_digest() -> i64;
    fn rs_exn_count() -> i64;
}

pub fn crc32_bytes(data: &[u8]) -> u32 {
    let mut h = Crc32::new();
    h.update(data);
    h.finalize()
}

pub fn reset_all() {
    unsafe { rs_reset() };
}

pub fn guard_term(node: u8, new_term: u64) -> i32 {
    unsafe { rs_guard_term(node as i32, new_term as i64) }
}

pub fn wal_append(node: u8, log_idx: u64, term: u64, payload: &[u8]) -> i32 {
    let crc = crc32_bytes(payload);
    unsafe {
        rs_wal_append(
            node as i32,
            log_idx as i64,
            term as i64,
            crc as i32,
            payload.as_ptr(),
            payload.len() as i32,
        )
    }
}

pub fn wal_find_slot(node: u8, log_idx: u64) -> i32 {
    unsafe { rs_wal_find_slot(node as i32, log_idx as i64) }
}

pub fn wal_read_verified(node: u8, log_idx: u64, dst: &mut [u8]) -> Option<usize> {
    let mut stored_crc: u32 = 0;
    let n = unsafe {
        rs_wal_read(
            node as i32,
            log_idx as i64,
            dst.as_mut_ptr(),
            dst.len() as i32,
            &mut stored_crc as *mut u32,
        )
    };
    if n < 0 {
        return None;
    }
    let len = n as usize;
    let computed = crc32_bytes(&dst[..len]);
    let ok = unsafe { rs_guard_crc(node as i32, log_idx as i64, stored_crc as i32, computed as i32) };
    if ok != 0 {
        return None;
    }
    Some(len)
}

pub fn guard_crc(node: u8, log_idx: u64, expected: u32, actual: u32) -> i32 {
    unsafe { rs_guard_crc(node as i32, log_idx as i64, expected as i32, actual as i32) }
}

pub fn wal_clear_node(node: u8, base_index: u64) {
    unsafe { rs_wal_clear_node(node as i32, base_index as i64) };
}

pub fn snap_write_chunk(node: u8, chunk_idx: u32, data: &[u8]) -> i32 {
    let crc = crc32_bytes(data);
    unsafe {
        rs_snap_write_chunk(
            node as i32,
            chunk_idx as i32,
            data.as_ptr(),
            data.len() as i32,
            crc as i32,
        )
    }
}

pub fn snap_set_meta(node: u8, last_idx: u64, last_term: u64, chunk_cnt: u32, total_bytes: u32) {
    unsafe {
        rs_snap_set_meta(
            node as i32,
            last_idx as i64,
            last_term as i64,
            chunk_cnt as i32,
            total_bytes as i32,
        );
    }
}

pub fn snap_read_chunk_verified(node: u8, chunk_idx: u32, dst: &mut [u8; 256]) -> Option<(usize, u32)> {
    let mut stored_crc: u32 = 0;
    let n = unsafe {
        rs_snap_read_chunk(
            node as i32,
            chunk_idx as i32,
            dst.as_mut_ptr(),
            &mut stored_crc as *mut u32,
        )
    };
    if n < 0 {
        return None;
    }
    let len = n as usize;
    let computed = crc32_bytes(&dst[..len]);
    let ok = unsafe { rs_guard_crc(node as i32, chunk_idx as i64, stored_crc as i32, computed as i32) };
    if ok != 0 {
        return None;
    }
    Some((len, stored_crc))
}

pub fn snap_chain_digest(node: u8) -> u64 {
    unsafe { rs_snap_chain_digest(node as i32) as u64 }
}

pub fn stats_digest() -> u64 {
    unsafe { rs_stats_digest() as u64 }
}

pub fn exn_count() -> u64 {
    unsafe { rs_exn_count() as u64 }
}
