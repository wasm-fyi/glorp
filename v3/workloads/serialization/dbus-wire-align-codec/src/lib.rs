mod sig;
mod wire;

use sig::{dbus_exn_fault_digest, dbus_exn_reset, parse_signature, DbusError, DbusType};
use wire::{marshal_message, unmarshal_message, DbusMessage, DbusVal, Endian};
use xxhash_rust::xxh3::xxh3_64;

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fnv_mix(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn build_complex_message(idx: u32, rng: &mut u64) -> DbusMessage {
    let r1 = splitmix64(rng);
    let r2 = splitmix64(rng);
    let endian = if (idx & 1) == 0 {
        Endian::Little
    } else {
        Endian::Big
    };

    // Build nested a{sv} properties dictionary (NetworkManager / systemd style)
    let dict_entry_ty = DbusType::DictEntry(Box::new(DbusType::Str), Box::new(DbusType::Variant));
    let props = DbusVal::Array(
        dict_entry_ty.clone(),
        vec![
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("ActiveState".into())),
                Box::new(DbusVal::Variant(DbusType::Str, Box::new(DbusVal::Str("active".into())))),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("MainPID".into())),
                Box::new(DbusVal::Variant(DbusType::Uint32, Box::new(DbusVal::Uint32(1024 + idx * 13)))),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("MemoryCurrent".into())),
                Box::new(DbusVal::Variant(
                    DbusType::Uint64,
                    Box::new(DbusVal::Uint64(r1 & 0x0FFF_FFFF)),
                )),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("CpuWeight".into())),
                Box::new(DbusVal::Variant(
                    DbusType::Double,
                    Box::new(DbusVal::Double(0.75 + (idx as f64) * 0.125)),
                )),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("Restart".into())),
                Box::new(DbusVal::Variant(
                    DbusType::Bool,
                    Box::new(DbusVal::Bool((idx & 2) == 0)),
                )),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("Priority".into())),
                Box::new(DbusVal::Variant(
                    DbusType::Int16,
                    Box::new(DbusVal::Int16(-((idx % 20) as i16))),
                )),
            ),
            DbusVal::DictEntry(
                Box::new(DbusVal::Str("Thresholds".into())),
                Box::new(DbusVal::Variant(
                    DbusType::Struct(vec![
                        DbusType::Byte,
                        DbusType::Uint64,
                        DbusType::Str
                    ]),
                    Box::new(DbusVal::Struct(vec![
                        DbusVal::Byte((idx & 0xFF) as u8),
                        DbusVal::Uint64(r2),
                        DbusVal::Str(format!("unit-{}", idx)),
                    ])),
                )),
            ),
        ],
    );

    // Empty array of 8-byte aligned structs to exercise D-Bus empty-array element-alignment rule!
    let empty_struct_arr = DbusVal::Array(
        DbusType::Struct(vec![DbusType::Uint64, DbusType::Byte]),
        vec![],
    );

    let invalidated = DbusVal::Array(
        DbusType::Str,
        vec![
            DbusVal::Str("ConditionTimestamp".into()),
            DbusVal::Str("ExecMainCode".into()),
        ],
    );

    DbusMessage {
        endian,
        msg_type: 4, // SIGNAL
        flags: 0x01,
        serial: 100 + idx,
        header_fields: vec![
            (1, DbusVal::ObjPath(format!("/org/freedesktop/systemd1/unit/svc_{}", idx))),
            (2, DbusVal::Str("org.freedesktop.DBus.Properties".into())),
            (3, DbusVal::Str("PropertiesChanged".into())),
            (7, DbusVal::Str(":1.42".into())),
        ],
        body: vec![
            DbusVal::Str("org.freedesktop.systemd1.Service".into()),
            props,
            invalidated,
            empty_struct_arr,
            DbusVal::Uint32(idx),
        ],
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { dbus_exn_reset() };

    let mut rng = 0x4442_5553_5749_5245u64;
    let mut acc = 14695981039346656037u64;

    // 1. Verify recursive signature parser & alignment rules
    let complex_sig = "sa{sv}asa(ty)(ysa{sy})";
    let parsed_sig = match parse_signature(complex_sig) {
        Ok(v) => v,
        Err(_) => return 0xDEAD0001,
    };
    let mut rt_sig = String::new();
    for t in &parsed_sig {
        t.write_sig(&mut rt_sig);
    }
    if rt_sig != complex_sig {
        return 0xDEAD0002;
    }

    // 2. Marshal & unmarshal 60 dual-endian D-Bus messages with dynamic alignment
    for i in 0..60u32 {
        let msg = build_complex_message(i, &mut rng);
        let wire1 = match marshal_message(&msg) {
            Ok(w) => w,
            Err(_) => return 0xDEAD1000 | (i as u64),
        };
        let dec = match unmarshal_message(&wire1) {
            Ok(d) => d,
            Err(_) => return 0xDEAD2000 | (i as u64),
        };
        if dec.endian != msg.endian
            || dec.msg_type != msg.msg_type
            || dec.flags != msg.flags
            || dec.serial != msg.serial
            || dec.body != msg.body
            || dec.header_fields.len() < msg.header_fields.len()
            || dec.header_fields[..msg.header_fields.len()] != msg.header_fields[..]
        {
            return 0xDEAD3000 | (i as u64);
        }
        let wire2 = match marshal_message(&dec) {
            Ok(w) => w,
            Err(_) => return 0xDEAD4000 | (i as u64),
        };
        if wire1 != wire2 {
            return 0xDEAD5000 | (i as u64);
        }
        acc = fnv_mix(acc, xxh3_64(&wire1));
    }

    // 3. Negative checks exercising Wasm 3.0 typed exceptions + branch-hinting
    let mut caught = 0u64;
    let sample = build_complex_message(0, &mut rng);
    let mut wire = marshal_message(&sample).unwrap();

    // 3a) Invalid endianness byte -> $exn_bad_endian
    let saved_end = wire[0];
    wire[0] = b'X';
    if matches!(unmarshal_message(&wire), Err(DbusError::BadEndian)) {
        caught += 1;
    }
    wire[0] = saved_end;

    // 3b) Non-zero 8-byte alignment padding byte after header fields -> $exn_bad_align
    // Find an alignment gap: corrupt byte 11 (reserved/end of serial) or inspect header array pad
    // Construct a minimal message with known 1-byte header field padding gap before 8-byte body:
    let pad_msg = DbusMessage {
        endian: Endian::Little,
        msg_type: 1,
        flags: 0,
        serial: 7,
        header_fields: vec![(1, DbusVal::ObjPath("/a".into()))],
        body: vec![DbusVal::Uint64(0x1122334455667788)],
    };
    let mut pad_wire = marshal_message(&pad_msg).unwrap();
    // Header fields array ends before 8-byte boundary; the padding byte right before the 8-byte u64 body is pad_wire.len() - 9
    let pad_idx = pad_wire.len() - 9;
    if pad_wire[pad_idx] == 0 {
        pad_wire[pad_idx] = 0xAA;
        if matches!(unmarshal_message(&pad_wire), Err(DbusError::BadAlign)) {
            caught += 1;
        }
    }

    // 3c) Invalid signatures -> $exn_bad_sig
    if matches!(parse_signature("a{sv"), Err(DbusError::BadSignature)) {
        caught += 1;
    }
    if matches!(parse_signature("{sv}"), Err(DbusError::BadSignature)) {
        caught += 1;
    }
    if matches!(parse_signature("()"), Err(DbusError::BadSignature)) {
        caught += 1;
    }

    // 3d) Interior NUL in string -> $exn_bad_str
    let bad_str_msg = DbusMessage {
        endian: Endian::Little,
        msg_type: 1,
        flags: 0,
        serial: 9,
        header_fields: vec![(1, DbusVal::ObjPath("/ok".into()))],
        body: vec![DbusVal::Str("abc\0def".into())],
    };
    let bad_str_wire = marshal_message(&bad_str_msg).unwrap();
    if matches!(unmarshal_message(&bad_str_wire), Err(DbusError::BadString)) {
        caught += 1;
    }

    if caught != 6 {
        return 0xDEAD9000 | caught;
    }

    let exn_dig = unsafe { dbus_exn_fault_digest() } as u32 as u64;
    acc = fnv_mix(acc, exn_dig);
    fnv_mix(acc, caught)
}
