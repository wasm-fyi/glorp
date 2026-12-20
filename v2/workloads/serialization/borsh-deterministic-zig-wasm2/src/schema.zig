const std = @import("std");
const borsh = @import("borsh.zig");

pub const ActionKind = enum(u8) {
    Transfer = 0,
    StakeDelegate = 1,
    GovernanceVote = 2,
    ContractInvoke = 3,
};

pub const ActionPayload = union(ActionKind) {
    Transfer: struct {
        amount: u64,
        memo_tag: u32,
    },
    StakeDelegate: struct {
        validator: [32]u8,
        lamports: u64,
        lockup_epochs: u16,
    },
    GovernanceVote: struct {
        proposal_id: u64,
        approve: bool,
        weight_bps: u16,
    },
    ContractInvoke: struct {
        method_id: u32,
        gas_limit: u64,
        calldata: []const u8,
    },

    pub fn encode(self: ActionPayload, enc: *borsh.Encoder) borsh.BorshError!void {
        try enc.writeByte(@intFromEnum(self));
        switch (self) {
            .Transfer => |t| {
                try enc.writeInt(u64, t.amount);
                try enc.writeInt(u32, t.memo_tag);
            },
            .StakeDelegate => |s| {
                try enc.writeBytesRaw(&s.validator);
                try enc.writeInt(u64, s.lamports);
                try enc.writeInt(u16, s.lockup_epochs);
            },
            .GovernanceVote => |g| {
                try enc.writeInt(u64, g.proposal_id);
                try enc.writeBool(g.approve);
                try enc.writeInt(u16, g.weight_bps);
            },
            .ContractInvoke => |c| {
                try enc.writeInt(u32, c.method_id);
                try enc.writeInt(u64, c.gas_limit);
                try enc.writeBytesVec(c.calldata);
            },
        }
    }

    pub fn decode(dec: *borsh.Decoder, alloc: std.mem.Allocator) borsh.BorshError!ActionPayload {
        const tag = try dec.readByte();
        return switch (tag) {
            0 => .{ .Transfer = .{
                .amount = try dec.readInt(u64),
                .memo_tag = try dec.readInt(u32),
            } },
            1 => .{ .StakeDelegate = .{
                .validator = try dec.readFixedBytes(32),
                .lamports = try dec.readInt(u64),
                .lockup_epochs = try dec.readInt(u16),
            } },
            2 => .{ .GovernanceVote = .{
                .proposal_id = try dec.readInt(u64),
                .approve = try dec.readBool(),
                .weight_bps = try dec.readInt(u16),
            } },
            3 => .{ .ContractInvoke = .{
                .method_id = try dec.readInt(u32),
                .gas_limit = try dec.readInt(u64),
                .calldata = try dec.readBytesVec(alloc),
            } },
            else => borsh.BorshError.InvalidEnumVariant,
        };
    }
};

pub const AccountMeta = struct {
    pubkey: [32]u8,
    is_signer: bool,
    is_writable: bool,

    pub fn encode(self: AccountMeta, enc: *borsh.Encoder) borsh.BorshError!void {
        try enc.writeBytesRaw(&self.pubkey);
        try enc.writeBool(self.is_signer);
        try enc.writeBool(self.is_writable);
    }

    pub fn decode(dec: *borsh.Decoder) borsh.BorshError!AccountMeta {
        return .{
            .pubkey = try dec.readFixedBytes(32),
            .is_signer = try dec.readBool(),
            .is_writable = try dec.readBool(),
        };
    }
};

pub const MetadataEntry = borsh.MapEntry([]const u8, i64);
pub const BalanceEntry = borsh.MapEntry(u32, u128);

pub const SignedTransaction = struct {
    version: u8,
    chain_id: u64,
    nonce: u64,
    fee_rate: f64,
    payer: [32]u8,
    sponsor: ?[32]u8,
    memo: ?[]const u8,
    accounts: []const AccountMeta,
    action: ActionPayload,
    attributes: []const MetadataEntry,
    balances: []const BalanceEntry,
    signature: [64]u8,

    fn encodeStrKey(enc: *borsh.Encoder, k: []const u8) borsh.BorshError!void {
        try enc.writeString(k);
    }

    fn encodeI64Val(enc: *borsh.Encoder, v: i64) borsh.BorshError!void {
        try enc.writeInt(i64, v);
    }

    fn encodeU32Key(enc: *borsh.Encoder, k: u32) borsh.BorshError!void {
        try enc.writeInt(u32, k);
    }

    fn encodeU128Val(enc: *borsh.Encoder, v: u128) borsh.BorshError!void {
        try enc.writeInt(u128, v);
    }

    pub fn encode(self: *const SignedTransaction, enc: *borsh.Encoder, alloc: std.mem.Allocator) borsh.BorshError!void {
        try enc.writeInt(u8, self.version);
        try enc.writeInt(u64, self.chain_id);
        try enc.writeInt(u64, self.nonce);
        try enc.writeF64(self.fee_rate);
        try enc.writeBytesRaw(&self.payer);

        if (self.sponsor) |sp| {
            try enc.writeOptionHeader(true);
            try enc.writeBytesRaw(&sp);
        } else {
            try enc.writeOptionHeader(false);
        }

        if (self.memo) |m| {
            try enc.writeOptionHeader(true);
            try enc.writeString(m);
        } else {
            try enc.writeOptionHeader(false);
        }

        if (self.accounts.len > std.math.maxInt(u32)) return borsh.BorshError.LengthOverflow;
        try enc.writeInt(u32, @intCast(self.accounts.len));
        for (self.accounts) |acc| {
            try acc.encode(enc);
        }

        try self.action.encode(enc);

        try enc.writeHashMap([]const u8, i64, self.attributes, alloc, encodeStrKey, encodeI64Val);
        try enc.writeHashMap(u32, u128, self.balances, alloc, encodeU32Key, encodeU128Val);

        try enc.writeBytesRaw(&self.signature);
    }

    pub fn decode(dec: *borsh.Decoder, alloc: std.mem.Allocator) borsh.BorshError!SignedTransaction {
        const version = try dec.readInt(u8);
        const chain_id = try dec.readInt(u64);
        const nonce = try dec.readInt(u64);
        const fee_rate = try dec.readF64();
        const payer = try dec.readFixedBytes(32);

        const sponsor: ?[32]u8 = if (try dec.readOptionHeader())
            try dec.readFixedBytes(32)
        else
            null;

        const memo: ?[]const u8 = if (try dec.readOptionHeader())
            try dec.readString(alloc)
        else
            null;

        const acc_len = try dec.readInt(u32);
        if (acc_len > 1024) return borsh.BorshError.LengthOverflow;
        const accounts = alloc.alloc(AccountMeta, acc_len) catch return borsh.BorshError.OutOfMemory;
        for (accounts) |*acc| {
            acc.* = try AccountMeta.decode(dec);
        }

        const action = try ActionPayload.decode(dec, alloc);

        const attr_len = try dec.readInt(u32);
        if (attr_len > 1024) return borsh.BorshError.LengthOverflow;
        const attributes = alloc.alloc(MetadataEntry, attr_len) catch return borsh.BorshError.OutOfMemory;
        for (attributes) |*attr| {
            attr.* = .{
                .key = try dec.readString(alloc),
                .val = try dec.readInt(i64),
            };
        }

        const bal_len = try dec.readInt(u32);
        if (bal_len > 1024) return borsh.BorshError.LengthOverflow;
        const balances = alloc.alloc(BalanceEntry, bal_len) catch return borsh.BorshError.OutOfMemory;
        for (balances) |*bal| {
            bal.* = .{
                .key = try dec.readInt(u32),
                .val = try dec.readInt(u128),
            };
        }

        const signature = try dec.readFixedBytes(64);
        try dec.finish();

        return .{
            .version = version,
            .chain_id = chain_id,
            .nonce = nonce,
            .fee_rate = fee_rate,
            .payer = payer,
            .sponsor = sponsor,
            .memo = memo,
            .accounts = accounts,
            .action = action,
            .attributes = attributes,
            .balances = balances,
            .signature = signature,
        };
    }
};
