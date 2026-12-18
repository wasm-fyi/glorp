#![no_std]

mod matcher;

use core::panic::PanicInfo;
use matcher::CompiledLike;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline(always)]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

const SERVICES: [&[u8]; 8] = [
    b"auth-gateway",
    b"Billing-Core",
    b"catalog_api",
    b"Order-Service",
    b"Payment_Edge",
    b"Search-Index",
    b"session-store",
    b"telemetry_ingest",
];

const REGIONS: [&[u8]; 6] = [
    b"us-east-1",
    b"us-west-2",
    b"eu-central-1",
    b"eu-west-1",
    b"ap-northeast-1",
    b"sa-east-1",
];

const PATHS: [&[u8]; 8] = [
    b"/v1/users/profile",
    b"/v2/orders/checkout_100%",
    b"/v1/billing/invoice_2026",
    b"/v2/Admin/AuditLog",
    b"/v1/search/query?q=caf\xc3\xa9",
    b"/v2/payments/refund_ok",
    b"/v1/healthz",
    b"/v2/metrics/cpu_load",
];

fn append_bytes(dst: &mut [u8], pos: &mut usize, src: &[u8]) {
    let mut i = 0usize;
    while i < src.len() && *pos < dst.len() {
        dst[*pos] = src[i];
        *pos += 1;
        i += 1;
    }
}

fn append_hex_u16(dst: &mut [u8], pos: &mut usize, v: u16) {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut shift = 12i32;
    while shift >= 0 && *pos < dst.len() {
        dst[*pos] = HEX[((v >> shift) & 0xF) as usize];
        *pos += 1;
        shift -= 4;
    }
}

fn verify_dp_equivalence() -> bool {
    let cases: [(&[u8], &[u8], bool); 10] = [
        (b"%a%a%a%a%a%c", b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab", false),
        (b"%a%a%a%a%a%b", b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab", true),
        (b"/v_/orders/checkout\\_100\\%", b"/v2/orders/checkout_100%", true),
        (b"/v_/orders/checkout\\_100\\%", b"/v2/orders/checkoutX100Z", false),
        (b"caf_%", b"caf\xc3\xa9-latte", true),
        (b"caf_%", b"cafe-latte", true),
        (b"AUTH-%-EU-____-_", b"auth-gateway-eu-east-1", true),
        (b"AUTH-%-EU-______-_", b"auth-gateway-eu-west-1", false),
        (b"prefix_only", b"prefix_only", false),
        (b"prefix\\_only", b"prefix_only", false),
    ];

    let mut i = 0usize;
    while i < cases.len() {
        let (pat, txt, icase) = cases[i];
        let compiled = CompiledLike::compile(pat, b'\\', icase);
        if compiled.matches(txt) != compiled.matches_dp_ref(txt) {
            return false;
        }
        i += 1;
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_dp_equivalence() {
        return 0xDEAD_0001_0000_0001;
    }

    const NUM_ROWS: usize = 1024;
    const ROW_STRIDE: usize = 80;

    let mut table_buf = [0u8; NUM_ROWS * ROW_STRIDE];
    let mut row_lens = [0u8; NUM_ROWS];
    let mut rng: u64 = 0x4C49_4B45_5F53_514C;

    let mut r = 0usize;
    while r < NUM_ROWS {
        let rnd = splitmix64(&mut rng);
        let svc = SERVICES[(rnd as usize) % SERVICES.len()];
        let reg = REGIONS[((rnd >> 8) as usize) % REGIONS.len()];
        let path = PATHS[((rnd >> 16) as usize) % PATHS.len()];
        let tag = ((rnd >> 24) & 0xFFFF) as u16;

        let row_slice = &mut table_buf[r * ROW_STRIDE..(r + 1) * ROW_STRIDE];
        let mut pos = 0usize;
        append_bytes(row_slice, &mut pos, reg);
        append_bytes(row_slice, &mut pos, b"::");
        append_bytes(row_slice, &mut pos, svc);
        append_bytes(row_slice, &mut pos, b"::");
        append_hex_u16(row_slice, &mut pos, tag);
        append_bytes(row_slice, &mut pos, path);
        row_lens[r] = pos as u8;
        r += 1;
    }

    let queries: [(&[u8], bool); 12] = [
        (b"us-east-1::%", false),
        (b"eu-%::billing-core::%", true),
        (b"%::Order-Service::____/v2/%", false),
        (b"%\\_api::%/v1/%", false),
        (b"%-west-_::%PAYMENT%refund\\_ok", true),
        (b"%checkout\\_100\\%", false),
        (b"%?q=caf_", false),
        (b"ap-northeast-1::%::____/v_/metrics/%", false),
        (b"%::session-store::%healthz", false),
        (b"__-____-_::%core%invoice\\_2026", true),
        (b"%Admin/AuditLog", false),
        (b"%admin/auditlog", true),
    ];

    let mut hash: u64 = 14695981039346656037;
    let mut qi = 0usize;
    while qi < queries.len() {
        let (pat, icase) = queries[qi];
        let compiled = CompiledLike::compile(pat, b'\\', icase);
        let mut match_count: u64 = 0;
        let mut matched_row_xor: u64 = 0;

        let mut row = 0usize;
        while row < NUM_ROWS {
            let len = row_lens[row] as usize;
            let text = &table_buf[row * ROW_STRIDE..row * ROW_STRIDE + len];
            if compiled.matches(text) {
                match_count += 1;
                matched_row_xor ^= (row as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
            }
            row += 1;
        }

        hash = fnv1a_u64(hash, match_count);
        hash = fnv1a_u64(hash, matched_row_xor);
        qi += 1;
    }

    hash
}
