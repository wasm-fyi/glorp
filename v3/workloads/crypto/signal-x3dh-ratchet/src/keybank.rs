use zeroize::Zeroize;

#[link(wasm_import_module = "keybank")]
extern "C" {
    fn kb_reset();
    fn kb_store_slot(slot: i32, src_ptr: *mut u8, tag: i32, ctr: i32) -> i32;
    fn kb_load_slot(slot: i32, dst_ptr: *mut u8) -> i32;
    fn kb_wipe_slot(slot: i32);
    fn kb_skip_put(dh_tag: i32, msg_n: i32, mk_ptr: *mut u8, skip_delta: i32, max_skip: i32) -> i32;
    fn kb_skip_take(dh_tag: i32, msg_n: i32, mk_out_ptr: *mut u8) -> i32;
    fn kb_guard_auth(ok: i32, code: i32) -> i32;
    fn kb_digest() -> u64;
}

pub const SLOT_A_IK_PRIV: i32 = 0;
pub const SLOT_A_EK_PRIV: i32 = 1;
pub const SLOT_B_IK_PRIV: i32 = 8;
pub const SLOT_B_SPK_PRIV: i32 = 9;
pub const SLOT_B_OPK_PRIV: i32 = 10;

pub const SLOT_A_RK: i32 = 16;
pub const SLOT_A_CKS: i32 = 17;
pub const SLOT_A_CKR: i32 = 18;
pub const SLOT_A_DHS_PRIV: i32 = 19;

pub const SLOT_B_RK: i32 = 24;
pub const SLOT_B_CKS: i32 = 25;
pub const SLOT_B_CKR: i32 = 26;
pub const SLOT_B_DHS_PRIV: i32 = 27;

pub fn reset() {
    unsafe { kb_reset() }
}

pub fn store_secret(slot: i32, key: &mut [u8; 32], tag: i32, ctr: i32) -> i32 {
    let rc = unsafe { kb_store_slot(slot, key.as_mut_ptr(), tag, ctr) };
    key.zeroize();
    rc
}

pub fn load_secret(slot: i32) -> Option<([u8; 32], i32)> {
    let mut buf = [0u8; 32];
    let rc = unsafe { kb_load_slot(slot, buf.as_mut_ptr()) };
    if rc < 0 {
        buf.zeroize();
        None
    } else {
        Some((buf, rc))
    }
}

pub fn wipe_slot(slot: i32) {
    unsafe { kb_wipe_slot(slot) }
}

pub fn skip_put(dh_tag: i32, msg_n: i32, mk: &mut [u8; 32], skip_delta: i32, max_skip: i32) -> i32 {
    let rc = unsafe { kb_skip_put(dh_tag, msg_n, mk.as_mut_ptr(), skip_delta, max_skip) };
    mk.zeroize();
    rc
}

pub fn skip_take(dh_tag: i32, msg_n: i32) -> Result<Option<[u8; 32]>, i32> {
    let mut buf = [0u8; 32];
    let rc = unsafe { kb_skip_take(dh_tag, msg_n, buf.as_mut_ptr()) };
    if rc == 1 {
        Ok(Some(buf))
    } else if rc == 0 {
        Ok(None)
    } else {
        buf.zeroize();
        Err(rc)
    }
}

pub fn guard_auth(ok: bool, code: i32) -> i32 {
    unsafe { kb_guard_auth(if ok { 1 } else { 0 }, code) }
}

pub fn digest() -> u64 {
    unsafe { kb_digest() }
}
