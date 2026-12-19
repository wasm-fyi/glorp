const std = @import("std");
const skinny = @import("skinny.zig");

/// 56-bit LFSR counter in TK1[0..7] for Romulus-N domain separation.
fn lfsr56(tk1: *[16]u8) void {
    const fb: u8 = if ((tk1[6] & 0x80) != 0) 0x95 else 0x00;
    var carry: u8 = 0;
    for (0..7) |i| {
        const next_carry = (tk1[i] >> 7) & 1;
        tk1[i] = (tk1[i] << 1) | carry;
        carry = next_carry;
    }
    tk1[0] ^= fb;
}

fn pad128(dst: *[16]u8, src: []const u8) void {
    @memset(dst, 0);
    if (src.len > 0) {
        @memcpy(dst[0..src.len], src);
    }
    if (src.len < 16) {
        dst[15] = @intCast(src.len);
    }
}

fn gFunc(s: *const [16]u8) [16]u8 {
    var out: [16]u8 = undefined;
    for (0..16) |i| {
        const x = s[i];
        out[i] = (x >> 1) | (((x >> 7) ^ (x & 1)) << 7);
    }
    return out;
}

fn rho(s: *[16]u8, m: []const u8, c: []u8) void {
    const g = gFunc(s);
    var m_blk: [16]u8 = undefined;
    pad128(&m_blk, m);
    for (0..m.len) |i| {
        c[i] = m[i] ^ g[i];
    }
    for (0..16) |i| {
        s[i] ^= m_blk[i];
    }
}

fn rhoInv(s: *[16]u8, c: []const u8, m: []u8) void {
    const g = gFunc(s);
    for (0..c.len) |i| {
        m[i] = c[i] ^ g[i];
    }
    var m_blk: [16]u8 = undefined;
    pad128(&m_blk, m);
    for (0..16) |i| {
        s[i] ^= m_blk[i];
    }
}

fn setCounterOne(tk1: *[16]u8, domain: u8) void {
    @memset(tk1, 0);
    tk1[0] = 1;
    tk1[7] = domain;
}

fn processAd(
    slot_base: u32,
    s: *[16]u8,
    tk1: *[16]u8,
    ad: []const u8,
    nonce: *const [16]u8,
    key: *const [16]u8,
) void {
    setCounterOne(tk1, 0x08);
    if (ad.len == 0) {
        lfsr56(tk1);
        tk1[7] = 0x1a;
        skinny.scheduleTweakey384(slot_base, tk1, nonce, key);
        skinny.encryptBlock(slot_base, s);
        return;
    }

    var off: usize = 0;
    while (off + 32 <= ad.len) : (off += 32) {
        for (0..16) |i| s[i] ^= ad[off + i];
        var tk2: [16]u8 = undefined;
        @memcpy(&tk2, ad[off + 16 .. off + 32]);
        skinny.scheduleTweakey384(slot_base, tk1, &tk2, key);
        skinny.encryptBlock(slot_base, s);
        lfsr56(tk1);
    }

    const rem = ad.len - off;
    if (rem == 0) {
        lfsr56(tk1);
        tk1[7] = 0x18;
        skinny.scheduleTweakey384(slot_base, tk1, nonce, key);
        skinny.encryptBlock(slot_base, s);
    } else if (rem <= 16) {
        var blk: [16]u8 = undefined;
        pad128(&blk, ad[off..]);
        for (0..16) |i| s[i] ^= blk[i];
        tk1[7] = if (rem == 16) 0x18 else 0x1a;
        skinny.scheduleTweakey384(slot_base, tk1, nonce, key);
        skinny.encryptBlock(slot_base, s);
    } else {
        for (0..16) |i| s[i] ^= ad[off + i];
        var tk2: [16]u8 = undefined;
        pad128(&tk2, ad[off + 16 ..]);
        skinny.scheduleTweakey384(slot_base, tk1, &tk2, key);
        skinny.encryptBlock(slot_base, s);
        lfsr56(tk1);
        tk1[7] = if (rem == 32) 0x18 else 0x1a;
        skinny.scheduleTweakey384(slot_base + 1, tk1, nonce, key);
        skinny.encryptBlock(slot_base + 1, s);
    }
}

pub fn romulusNEncrypt(
    slot_base: u32,
    key: *const [16]u8,
    nonce: *const [16]u8,
    ad: []const u8,
    pt: []const u8,
    ct_out: []u8,
    tag_out: *[16]u8,
) void {
    var s: [16]u8 = @splat(0);
    var tk1: [16]u8 = undefined;

    processAd(slot_base, &s, &tk1, ad, nonce, key);

    setCounterOne(&tk1, 0x04);
    var off: usize = 0;
    while (off + 16 <= pt.len) : (off += 16) {
        rho(&s, pt[off .. off + 16], ct_out[off .. off + 16]);
        tk1[7] = if (off + 16 == pt.len) 0x14 else 0x04;
        skinny.scheduleTweakey384(slot_base + 2, &tk1, nonce, key);
        skinny.encryptBlock(slot_base + 2, &s);
        lfsr56(&tk1);
    }

    const rem = pt.len - off;
    if (rem > 0 or pt.len == 0) {
        if (rem > 0) {
            rho(&s, pt[off..], ct_out[off..]);
        }
        tk1[7] = 0x15;
        skinny.scheduleTweakey384(slot_base + 3, &tk1, nonce, key);
        skinny.encryptBlock(slot_base + 3, &s);
    }

    tag_out.* = gFunc(&s);
}

pub fn romulusNDecrypt(
    slot_base: u32,
    key: *const [16]u8,
    nonce: *const [16]u8,
    ad: []const u8,
    ct: []const u8,
    tag: *const [16]u8,
    pt_out: []u8,
) bool {
    var s: [16]u8 = @splat(0);
    var tk1: [16]u8 = undefined;

    processAd(slot_base, &s, &tk1, ad, nonce, key);

    setCounterOne(&tk1, 0x04);
    var off: usize = 0;
    while (off + 16 <= ct.len) : (off += 16) {
        rhoInv(&s, ct[off .. off + 16], pt_out[off .. off + 16]);
        tk1[7] = if (off + 16 == ct.len) 0x14 else 0x04;
        skinny.scheduleTweakey384(slot_base + 2, &tk1, nonce, key);
        skinny.encryptBlock(slot_base + 2, &s);
        lfsr56(&tk1);
    }

    const rem = ct.len - off;
    if (rem > 0 or ct.len == 0) {
        if (rem > 0) {
            rhoInv(&s, ct[off..], pt_out[off..]);
        }
        tk1[7] = 0x15;
        skinny.scheduleTweakey384(slot_base + 3, &tk1, nonce, key);
        skinny.encryptBlock(slot_base + 3, &s);
    }

    const expected_tag = gFunc(&s);
    return std.crypto.timing_safe.eql([16]u8, expected_tag, tag.*);
}
