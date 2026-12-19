use crate::sig::{
    dbus_exn_align_check, dbus_exn_raise_guard, parse_signature, DbusError, DbusType,
};
use byteorder::{BigEndian, ByteOrder, LittleEndian};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Endian {
    Little,
    Big,
}

#[derive(Debug, Clone, PartialEq)]
pub enum DbusVal {
    Byte(u8),
    Bool(bool),
    Int16(i16),
    Uint16(u16),
    Int32(i32),
    Uint32(u32),
    Int64(i64),
    Uint64(u64),
    Double(f64),
    UnixFd(u32),
    Str(String),
    ObjPath(String),
    Signature(String),
    Variant(DbusType, Box<DbusVal>),
    Array(DbusType, Vec<DbusVal>),
    Struct(Vec<DbusVal>),
    DictEntry(Box<DbusVal>, Box<DbusVal>),
}

impl DbusVal {
    pub fn val_type(&self) -> DbusType {
        match self {
            DbusVal::Byte(_) => DbusType::Byte,
            DbusVal::Bool(_) => DbusType::Bool,
            DbusVal::Int16(_) => DbusType::Int16,
            DbusVal::Uint16(_) => DbusType::Uint16,
            DbusVal::Int32(_) => DbusType::Int32,
            DbusVal::Uint32(_) => DbusType::Uint32,
            DbusVal::Int64(_) => DbusType::Int64,
            DbusVal::Uint64(_) => DbusType::Uint64,
            DbusVal::Double(_) => DbusType::Double,
            DbusVal::UnixFd(_) => DbusType::UnixFd,
            DbusVal::Str(_) => DbusType::Str,
            DbusVal::ObjPath(_) => DbusType::ObjPath,
            DbusVal::Signature(_) => DbusType::Signature,
            DbusVal::Variant(_, _) => DbusType::Variant,
            DbusVal::Array(elem, _) => DbusType::Array(Box::new(elem.clone())),
            DbusVal::Struct(fs) => {
                DbusType::Struct(fs.iter().map(|f| f.val_type()).collect())
            }
            DbusVal::DictEntry(k, v) => {
                DbusType::DictEntry(Box::new(k.val_type()), Box::new(v.val_type()))
            }
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct DbusMessage {
    pub endian: Endian,
    pub msg_type: u8,
    pub flags: u8,
    pub serial: u32,
    pub header_fields: Vec<(u8, DbusVal)>,
    pub body: Vec<DbusVal>,
}

fn pad_to(buf: &mut Vec<u8>, align: usize) {
    let rem = buf.len() & (align - 1);
    if rem != 0 {
        let n = align - rem;
        buf.resize(buf.len() + n, 0u8);
    }
}

fn put_u16(buf: &mut Vec<u8>, e: Endian, v: u16) {
    let mut b = [0u8; 2];
    match e {
        Endian::Little => LittleEndian::write_u16(&mut b, v),
        Endian::Big => BigEndian::write_u16(&mut b, v),
    }
    buf.extend_from_slice(&b);
}

fn put_u32(buf: &mut Vec<u8>, e: Endian, v: u32) {
    let mut b = [0u8; 4];
    match e {
        Endian::Little => LittleEndian::write_u32(&mut b, v),
        Endian::Big => BigEndian::write_u32(&mut b, v),
    }
    buf.extend_from_slice(&b);
}

fn put_u64(buf: &mut Vec<u8>, e: Endian, v: u64) {
    let mut b = [0u8; 8];
    match e {
        Endian::Little => LittleEndian::write_u64(&mut b, v),
        Endian::Big => BigEndian::write_u64(&mut b, v),
    }
    buf.extend_from_slice(&b);
}

fn write_val(buf: &mut Vec<u8>, e: Endian, val: &DbusVal) -> Result<(), DbusError> {
    let ty = val.val_type();
    pad_to(buf, ty.alignment());
    match val {
        DbusVal::Byte(v) => buf.push(*v),
        DbusVal::Bool(v) => put_u32(buf, e, if *v { 1 } else { 0 }),
        DbusVal::Int16(v) => put_u16(buf, e, *v as u16),
        DbusVal::Uint16(v) => put_u16(buf, e, *v),
        DbusVal::Int32(v) => put_u32(buf, e, *v as u32),
        DbusVal::Uint32(v) | DbusVal::UnixFd(v) => put_u32(buf, e, *v),
        DbusVal::Int64(v) => put_u64(buf, e, *v as u64),
        DbusVal::Uint64(v) => put_u64(buf, e, *v),
        DbusVal::Double(v) => put_u64(buf, e, v.to_bits()),
        DbusVal::Str(s) | DbusVal::ObjPath(s) => {
            put_u32(buf, e, s.len() as u32);
            buf.extend_from_slice(s.as_bytes());
            buf.push(0);
        }
        DbusVal::Signature(s) => {
            if s.len() > 255 {
                return Err(DbusError::BadSignature);
            }
            buf.push(s.len() as u8);
            buf.extend_from_slice(s.as_bytes());
            buf.push(0);
        }
        DbusVal::Variant(inner_ty, inner_val) => {
            let mut sig = String::new();
            inner_ty.write_sig(&mut sig);
            buf.push(sig.len() as u8);
            buf.extend_from_slice(sig.as_bytes());
            buf.push(0);
            write_val(buf, e, inner_val)?;
        }
        DbusVal::Array(elem_ty, items) => {
            let len_pos = buf.len();
            put_u32(buf, e, 0);
            // D-Bus spec: always align to element alignment after length, even if array is empty
            pad_to(buf, elem_ty.alignment());
            let data_start = buf.len();
            for item in items {
                write_val(buf, e, item)?;
            }
            let byte_len = (buf.len() - data_start) as u32;
            match e {
                Endian::Little => LittleEndian::write_u32(&mut buf[len_pos..len_pos + 4], byte_len),
                Endian::Big => BigEndian::write_u32(&mut buf[len_pos..len_pos + 4], byte_len),
            }
        }
        DbusVal::Struct(fields) => {
            for f in fields {
                write_val(buf, e, f)?;
            }
        }
        DbusVal::DictEntry(k, v) => {
            write_val(buf, e, k)?;
            write_val(buf, e, v)?;
        }
    }
    Ok(())
}

pub fn marshal_message(msg: &DbusMessage) -> Result<Vec<u8>, DbusError> {
    let mut body_sig = String::new();
    for v in &msg.body {
        v.val_type().write_sig(&mut body_sig);
    }
    // Validate body signature through recursive parser
    let _ = parse_signature(&body_sig)?;

    let mut hdr_fields = msg.header_fields.clone();
    if !body_sig.is_empty() && !hdr_fields.iter().any(|(c, _)| *c == 8) {
        hdr_fields.push((8, DbusVal::Signature(body_sig)));
    }

    let mut out = Vec::with_capacity(256);
    out.push(match msg.endian {
        Endian::Little => b'l',
        Endian::Big => b'B',
    });
    out.push(msg.msg_type);
    out.push(msg.flags);
    out.push(1u8); // D-Bus major protocol version 1
    let body_len_pos = out.len();
    put_u32(&mut out, msg.endian, 0);
    put_u32(&mut out, msg.endian, msg.serial);

    // Header fields array a(yv)
    let fields_vals: Vec<DbusVal> = hdr_fields
        .into_iter()
        .map(|(code, val)| {
            let vty = val.val_type();
            DbusVal::Struct(vec![DbusVal::Byte(code), DbusVal::Variant(vty, Box::new(val))])
        })
        .collect();
    let arr_val = DbusVal::Array(
        DbusType::Struct(vec![DbusType::Byte, DbusType::Variant]),
        fields_vals,
    );
    write_val(&mut out, msg.endian, &arr_val)?;
    pad_to(&mut out, 8);

    let body_start = out.len();
    for v in &msg.body {
        write_val(&mut out, msg.endian, v)?;
    }
    let body_len = (out.len() - body_start) as u32;
    match msg.endian {
        Endian::Little => LittleEndian::write_u32(&mut out[body_len_pos..body_len_pos + 4], body_len),
        Endian::Big => BigEndian::write_u32(&mut out[body_len_pos..body_len_pos + 4], body_len),
    }
    Ok(out)
}

fn align_read(buf: &[u8], pos: &mut usize, align: usize) -> Result<(), DbusError> {
    let rc = unsafe { dbus_exn_align_check(buf.as_ptr(), *pos, align, buf.len()) };
    if rc < 0 {
        return Err(if rc == -2 {
            DbusError::BadAlign
        } else {
            DbusError::Bounds
        });
    }
    *pos = rc as usize;
    Ok(())
}

fn read_bytes<'a>(buf: &'a [u8], pos: &mut usize, n: usize) -> Result<&'a [u8], DbusError> {
    if *pos + n > buf.len() {
        unsafe {
            let _ = dbus_exn_raise_guard(5, *pos as i32, n as i32);
        }
        return Err(DbusError::Bounds);
    }
    let s = &buf[*pos..*pos + n];
    *pos += n;
    Ok(s)
}

fn read_u16(buf: &[u8], pos: &mut usize, e: Endian) -> Result<u16, DbusError> {
    align_read(buf, pos, 2)?;
    let s = read_bytes(buf, pos, 2)?;
    Ok(match e {
        Endian::Little => LittleEndian::read_u16(s),
        Endian::Big => BigEndian::read_u16(s),
    })
}

fn read_u32(buf: &[u8], pos: &mut usize, e: Endian) -> Result<u32, DbusError> {
    align_read(buf, pos, 4)?;
    let s = read_bytes(buf, pos, 4)?;
    Ok(match e {
        Endian::Little => LittleEndian::read_u32(s),
        Endian::Big => BigEndian::read_u32(s),
    })
}

fn read_u64(buf: &[u8], pos: &mut usize, e: Endian) -> Result<u64, DbusError> {
    align_read(buf, pos, 8)?;
    let s = read_bytes(buf, pos, 8)?;
    Ok(match e {
        Endian::Little => LittleEndian::read_u64(s),
        Endian::Big => BigEndian::read_u64(s),
    })
}

fn read_string_common(buf: &[u8], pos: &mut usize, e: Endian, is_obj_path: bool) -> Result<String, DbusError> {
    let slen = read_u32(buf, pos, e)? as usize;
    let raw = read_bytes(buf, pos, slen)?;
    let nul = read_bytes(buf, pos, 1)?[0];
    if nul != 0 || raw.contains(&0) {
        unsafe {
            let _ = dbus_exn_raise_guard(4, *pos as i32, slen as i32);
        }
        return Err(DbusError::BadString);
    }
    let s = core::str::from_utf8(raw).map_err(|_| {
        unsafe {
            let _ = dbus_exn_raise_guard(4, *pos as i32, 1);
        }
        DbusError::BadString
    })?;
    if is_obj_path && !s.starts_with('/') {
        unsafe {
            let _ = dbus_exn_raise_guard(4, *pos as i32, 2);
        }
        return Err(DbusError::BadString);
    }
    Ok(String::from(s))
}

fn read_sig_str(buf: &[u8], pos: &mut usize) -> Result<String, DbusError> {
    let slen = read_bytes(buf, pos, 1)?[0] as usize;
    let raw = read_bytes(buf, pos, slen)?;
    let nul = read_bytes(buf, pos, 1)?[0];
    if nul != 0 || raw.contains(&0) {
        unsafe {
            let _ = dbus_exn_raise_guard(4, *pos as i32, 3);
        }
        return Err(DbusError::BadString);
    }
    let s = core::str::from_utf8(raw).map_err(|_| DbusError::BadString)?;
    Ok(String::from(s))
}

fn read_val(buf: &[u8], pos: &mut usize, e: Endian, ty: &DbusType) -> Result<DbusVal, DbusError> {
    match ty {
        DbusType::Byte => Ok(DbusVal::Byte(read_bytes(buf, pos, 1)?[0])),
        DbusType::Bool => {
            let v = read_u32(buf, pos, e)?;
            if v > 1 {
                unsafe {
                    let _ = dbus_exn_raise_guard(3, *pos as i32, v as i32);
                }
                return Err(DbusError::BadSignature);
            }
            Ok(DbusVal::Bool(v == 1))
        }
        DbusType::Int16 => Ok(DbusVal::Int16(read_u16(buf, pos, e)? as i16)),
        DbusType::Uint16 => Ok(DbusVal::Uint16(read_u16(buf, pos, e)?)),
        DbusType::Int32 => Ok(DbusVal::Int32(read_u32(buf, pos, e)? as i32)),
        DbusType::Uint32 => Ok(DbusVal::Uint32(read_u32(buf, pos, e)?)),
        DbusType::UnixFd => Ok(DbusVal::UnixFd(read_u32(buf, pos, e)?)),
        DbusType::Int64 => Ok(DbusVal::Int64(read_u64(buf, pos, e)? as i64)),
        DbusType::Uint64 => Ok(DbusVal::Uint64(read_u64(buf, pos, e)?)),
        DbusType::Double => Ok(DbusVal::Double(f64::from_bits(read_u64(buf, pos, e)?))),
        DbusType::Str => Ok(DbusVal::Str(read_string_common(buf, pos, e, false)?)),
        DbusType::ObjPath => Ok(DbusVal::ObjPath(read_string_common(buf, pos, e, true)?)),
        DbusType::Signature => {
            let s = read_sig_str(buf, pos)?;
            let _ = parse_signature(&s)?;
            Ok(DbusVal::Signature(s))
        }
        DbusType::Variant => {
            let s = read_sig_str(buf, pos)?;
            let mut parsed = parse_signature(&s)?;
            if parsed.len() != 1 {
                return Err(DbusError::BadSignature);
            }
            let inner_ty = parsed.remove(0);
            let inner_val = read_val(buf, pos, e, &inner_ty)?;
            Ok(DbusVal::Variant(inner_ty, Box::new(inner_val)))
        }
        DbusType::Array(elem_ty) => {
            let byte_len = read_u32(buf, pos, e)? as usize;
            align_read(buf, pos, elem_ty.alignment())?;
            let end_pos = *pos + byte_len;
            if end_pos > buf.len() {
                unsafe {
                    let _ = dbus_exn_raise_guard(5, end_pos as i32, buf.len() as i32);
                }
                return Err(DbusError::Bounds);
            }
            let mut items = Vec::new();
            while *pos < end_pos {
                items.push(read_val(&buf[..end_pos], pos, e, elem_ty)?);
            }
            if *pos != end_pos {
                return Err(DbusError::BodyMismatch);
            }
            Ok(DbusVal::Array((**elem_ty).clone(), items))
        }
        DbusType::Struct(fields) => {
            align_read(buf, pos, 8)?;
            let mut out = Vec::with_capacity(fields.len());
            for f in fields {
                out.push(read_val(buf, pos, e, f)?);
            }
            Ok(DbusVal::Struct(out))
        }
        DbusType::DictEntry(k, v) => {
            align_read(buf, pos, 8)?;
            let kv = read_val(buf, pos, e, k)?;
            let vv = read_val(buf, pos, e, v)?;
            Ok(DbusVal::DictEntry(Box::new(kv), Box::new(vv)))
        }
    }
}

pub fn unmarshal_message(buf: &[u8]) -> Result<DbusMessage, DbusError> {
    if buf.len() < 16 {
        return Err(DbusError::Bounds);
    }
    let endian = match buf[0] {
        b'l' => Endian::Little,
        b'B' => Endian::Big,
        other => {
            unsafe {
                let _ = dbus_exn_raise_guard(1, other as i32, 0);
            }
            return Err(DbusError::BadEndian);
        }
    };
    let msg_type = buf[1];
    let flags = buf[2];
    let version = buf[3];
    if version != 1 || msg_type == 0 || msg_type > 4 {
        return Err(DbusError::BadSignature);
    }
    let body_len = match endian {
        Endian::Little => LittleEndian::read_u32(&buf[4..8]) as usize,
        Endian::Big => BigEndian::read_u32(&buf[4..8]) as usize,
    };
    let serial = match endian {
        Endian::Little => LittleEndian::read_u32(&buf[8..12]),
        Endian::Big => BigEndian::read_u32(&buf[8..12]),
    };

    let mut pos = 12usize;
    let hdr_arr_ty = DbusType::Array(Box::new(DbusType::Struct(vec![
        DbusType::Byte,
        DbusType::Variant,
    ])));
    let hdr_val = read_val(buf, &mut pos, endian, &hdr_arr_ty)?;
    align_read(buf, &mut pos, 8)?;

    let mut header_fields = Vec::new();
    let mut body_sig = String::new();
    if let DbusVal::Array(_, items) = hdr_val {
        for item in items {
            if let DbusVal::Struct(mut fs) = item {
                let code = match fs[0] {
                    DbusVal::Byte(c) => c,
                    _ => return Err(DbusError::BadSignature),
                };
                if let DbusVal::Variant(_, inner) = fs.remove(1) {
                    if code == 8 {
                        if let DbusVal::Signature(ref s) = *inner {
                            body_sig = s.clone();
                        }
                    }
                    header_fields.push((code, *inner));
                }
            }
        }
    }

    if pos + body_len != buf.len() {
        return Err(DbusError::BodyMismatch);
    }

    let body_types = parse_signature(&body_sig)?;
    let mut body = Vec::with_capacity(body_types.len());
    for ty in &body_types {
        body.push(read_val(buf, &mut pos, endian, ty)?);
    }
    if pos != buf.len() {
        return Err(DbusError::BodyMismatch);
    }

    Ok(DbusMessage {
        endian,
        msg_type,
        flags,
        serial,
        header_fields,
        body,
    })
}
