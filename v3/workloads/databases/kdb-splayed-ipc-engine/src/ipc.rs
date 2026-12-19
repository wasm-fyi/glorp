// Kdb+ IPC (-8! / -9!) Binary Wire Serializer/Deserializer + Wasm Exception Guard

use byteorder::{LittleEndian, ReadBytesExt, WriteBytesExt};
use std::io::Cursor;

#[link(wasm_import_module = "kdb_rt")]
extern "C" {
    fn ipc_validate_frame(buf: *const u8, len: u32) -> i32;
}

pub const QTYPE_I32_VEC: u8 = 6;
pub const QTYPE_I64_VEC: u8 = 7;
pub const QTYPE_F32_VEC: u8 = 8;
pub const QTYPE_TIMESTAMP_VEC: u8 = 12;

pub fn encode_ipc_i64_vec(qtype: u8, data: &[i64]) -> Vec<u8> {
    let total_len = 14 + data.len() * 8;
    let mut buf = Vec::with_capacity(total_len);
    buf.write_u8(1).unwrap(); // little-endian
    buf.write_u8(2).unwrap(); // response msg
    buf.write_u8(0).unwrap(); // uncompressed
    buf.write_u8(0).unwrap(); // reserved
    buf.write_u32::<LittleEndian>(total_len as u32).unwrap();
    buf.write_u8(qtype).unwrap();
    buf.write_u8(0).unwrap(); // attr
    buf.write_u32::<LittleEndian>(data.len() as u32).unwrap();
    for &v in data {
        buf.write_i64::<LittleEndian>(v).unwrap();
    }
    buf
}

pub fn encode_ipc_f32_vec(data: &[f32]) -> Vec<u8> {
    let total_len = 14 + data.len() * 4;
    let mut buf = Vec::with_capacity(total_len);
    buf.write_u8(1).unwrap();
    buf.write_u8(1).unwrap();
    buf.write_u8(0).unwrap();
    buf.write_u8(0).unwrap();
    buf.write_u32::<LittleEndian>(total_len as u32).unwrap();
    buf.write_u8(QTYPE_F32_VEC).unwrap();
    buf.write_u8(0).unwrap();
    buf.write_u32::<LittleEndian>(data.len() as u32).unwrap();
    for &v in data {
        buf.write_f32::<LittleEndian>(v).unwrap();
    }
    buf
}

pub fn decode_ipc_i64_vec(frame: &[u8]) -> Result<Vec<i64>, i32> {
    let n = unsafe { ipc_validate_frame(frame.as_ptr(), frame.len() as u32) };
    if n < 0 {
        return Err(-n);
    }
    let count = n as usize;
    let expected = 14 + count * 8;
    if frame.len() < expected {
        return Err(99);
    }
    let mut cur = Cursor::new(&frame[14..expected]);
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(cur.read_i64::<LittleEndian>().unwrap());
    }
    Ok(out)
}

pub fn decode_ipc_f32_vec(frame: &[u8]) -> Result<Vec<f32>, i32> {
    let n = unsafe { ipc_validate_frame(frame.as_ptr(), frame.len() as u32) };
    if n < 0 {
        return Err(-n);
    }
    let count = n as usize;
    let expected = 14 + count * 4;
    if frame.len() < expected {
        return Err(99);
    }
    let mut cur = Cursor::new(&frame[14..expected]);
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(cur.read_f32::<LittleEndian>().unwrap());
    }
    Ok(out)
}
