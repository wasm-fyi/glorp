const std = @import("std");
const proto = @import("proto.zig");
const tensor = @import("tensor.zig");

pub const VerifyReport = struct {
    ir_version: i64 = 0,
    opset_version: i64 = 0,
    node_count: u64 = 0,
    initializer_count: u64 = 0,
    external_tensors: u64 = 0,
    inline_tensors: u64 = 0,
    total_weight_bytes: u64 = 0,
    ssa_edges_verified: u64 = 0,
    alignment_checks_passed: u64 = 0,
    decoded_digest: u64 = 0,
};

/// Independently parse a binary ONNX ModelProto from wire bytes,
/// validate SSA topological ordering, tensor byte lengths, 64-byte alignment
/// in memory64, and recompute cryptographic weight digests.
pub fn verifyModelProto(
    gpa: std.mem.Allocator,
    model_bytes: []const u8,
    packer: *const tensor.WeightSlabPacker,
) !VerifyReport {
    var report = VerifyReport{};
    var r = proto.ProtoReader.init(model_bytes);
    var graph_bytes: []const u8 = &.{};

    var digest: u64 = 0xcbf29ce484222325;

    while (!r.eof()) {
        const tag = try r.readTag();
        switch (tag.field) {
            1 => report.ir_version = try r.readSignedVarint(),
            2, 3, 4, 6 => {
                const s = try r.readBytes();
                digest = mixBytes(digest, s);
            },
            5 => {
                const mv = try r.readSignedVarint();
                digest = mixU64(digest, @bitCast(mv));
            },
            7 => {
                graph_bytes = try r.readBytes();
            },
            8 => {
                const opset_bytes = try r.readBytes();
                var ordr = proto.ProtoReader.init(opset_bytes);
                while (!ordr.eof()) {
                    const ot = try ordr.readTag();
                    if (ot.field == 2) {
                        report.opset_version = try ordr.readSignedVarint();
                    } else {
                        try ordr.skipField(ot.wire);
                    }
                }
            },
            14 => {
                const kv = try r.readBytes();
                digest = mixBytes(digest, kv);
            },
            else => try r.skipField(tag.wire),
        }
    }

    if (report.ir_version < 7 or report.opset_version < 13 or graph_bytes.len == 0) {
        return error.InvalidModelProtoHeader;
    }

    // First pass over GraphProto: collect graph inputs & initializers into defined-symbol table
    var defined = std.StringHashMapUnmanaged(void).empty;
    var node_slices = std.ArrayListUnmanaged([]const u8).empty;

    var gr = proto.ProtoReader.init(graph_bytes);
    while (!gr.eof()) {
        const tag = try gr.readTag();
        switch (tag.field) {
            1 => {
                const nb = try gr.readBytes();
                try node_slices.append(gpa, nb);
            },
            2 => {
                const gname = try gr.readBytes();
                digest = mixBytes(digest, gname);
            },
            5 => {
                const tb = try gr.readBytes();
                const t_info = try parseAndVerifyTensor(tb, packer);
                try defined.put(gpa, t_info.name, {});
                report.initializer_count += 1;
                if (t_info.is_external) {
                    report.external_tensors += 1;
                    report.alignment_checks_passed += 1;
                } else {
                    report.inline_tensors += 1;
                }
                report.total_weight_bytes += t_info.byte_len;
                digest = mixU64(digest, t_info.weight_hash);
            },
            11 => {
                const vb = try gr.readBytes();
                const vname = try parseValueInfoName(vb);
                try defined.put(gpa, vname, {});
                digest = mixBytes(digest, vname);
            },
            12 => {
                const vb = try gr.readBytes();
                const vname = try parseValueInfoName(vb);
                digest = mixBytes(digest, vname);
            },
            else => try gr.skipField(tag.wire),
        }
    }

    // Second pass: verify every NodeProto in topological order satisfies SSA definition invariant
    for (node_slices.items) |nb| {
        var nr = proto.ProtoReader.init(nb);
        var outputs = std.ArrayListUnmanaged([]const u8).empty;
        var op_type: []const u8 = "";

        while (!nr.eof()) {
            const tag = try nr.readTag();
            switch (tag.field) {
                1 => {
                    const inp = try nr.readBytes();
                    if (inp.len > 0) {
                        if (!defined.contains(inp)) return error.UndefinedTensorInput;
                        report.ssa_edges_verified += 1;
                        digest = mixBytes(digest, inp);
                    }
                },
                2 => {
                    const outp = try nr.readBytes();
                    try outputs.append(gpa, outp);
                },
                3 => {
                    const nname = try nr.readBytes();
                    digest = mixBytes(digest, nname);
                },
                4 => {
                    op_type = try nr.readBytes();
                    digest = mixBytes(digest, op_type);
                },
                5 => {
                    const ab = try nr.readBytes();
                    digest = mixBytes(digest, ab);
                },
                else => try nr.skipField(tag.wire),
            }
        }
        if (op_type.len == 0) return error.MissingOpType;
        for (outputs.items) |o| {
            if (defined.contains(o)) return error.DuplicateSsaOutput;
            try defined.put(gpa, o, {});
        }
        report.node_count += 1;
    }

    // Verify graph output "logits" was produced
    if (!defined.contains("logits")) return error.MissingGraphOutput;

    report.decoded_digest = digest;
    return report;
}

fn parseValueInfoName(vb: []const u8) ![]const u8 {
    var r = proto.ProtoReader.init(vb);
    while (!r.eof()) {
        const tag = try r.readTag();
        if (tag.field == 1) return try r.readBytes();
        try r.skipField(tag.wire);
    }
    return error.MissingValueInfoName;
}

const ParsedTensorInfo = struct {
    name: []const u8,
    byte_len: u64,
    is_external: bool,
    weight_hash: u64,
};

fn parseAndVerifyTensor(
    tb: []const u8,
    packer: *const tensor.WeightSlabPacker,
) !ParsedTensorInfo {
    var r = proto.ProtoReader.init(tb);
    var name: []const u8 = "";
    var dtype_raw: i32 = 0;
    var elem_count: u64 = 1;
    var has_dims = false;
    var raw_data: []const u8 = &.{};
    var data_loc: i32 = 0;
    var ext_offset: u64 = 0;
    var ext_length: u64 = 0;
    var ext_vaddr: u64 = 0;

    while (!r.eof()) {
        const tag = try r.readTag();
        switch (tag.field) {
            1 => {
                if (tag.wire == .len_delim) {
                    const packed_dims = try r.readBytes();
                    var dr = proto.ProtoReader.init(packed_dims);
                    while (!dr.eof()) {
                        const d = try dr.readSignedVarint();
                        if (d <= 0) return error.InvalidTensorDim;
                        elem_count *= @intCast(d);
                        has_dims = true;
                    }
                } else {
                    const d = try r.readSignedVarint();
                    if (d <= 0) return error.InvalidTensorDim;
                    elem_count *= @intCast(d);
                    has_dims = true;
                }
            },
            2 => dtype_raw = @intCast(try r.readSignedVarint()),
            8 => name = try r.readBytes(),
            9 => raw_data = try r.readBytes(),
            13 => {
                const kv = try r.readBytes();
                var kr = proto.ProtoReader.init(kv);
                var k: []const u8 = "";
                var v: []const u8 = "";
                while (!kr.eof()) {
                    const kt = try kr.readTag();
                    if (kt.field == 1) k = try kr.readBytes() else if (kt.field == 2) v = try kr.readBytes() else try kr.skipField(kt.wire);
                }
                if (std.mem.eql(u8, k, "offset")) {
                    ext_offset = try tensor.parseU64(v);
                } else if (std.mem.eql(u8, k, "length")) {
                    ext_length = try tensor.parseU64(v);
                } else if (std.mem.eql(u8, k, "mem64_vaddr")) {
                    ext_vaddr = try tensor.parseU64(v);
                }
            },
            14 => data_loc = @intCast(try r.readSignedVarint()),
            else => try r.skipField(tag.wire),
        }
    }

    if (!has_dims or name.len == 0) return error.IncompleteTensorProto;
    const dtype: proto.DataType = @enumFromInt(dtype_raw);
    const expected_bytes = elem_count * @as(u64, @intCast(dtype.byteSize()));

    if (data_loc == @intFromEnum(proto.DataLocation.external)) {
        // Strict 64-byte alignment check on both physical slab offset and memory64 virtual address
        if ((ext_offset & (tensor.ALIGNMENT - 1)) != 0) return error.UnalignedExternalOffset;
        if ((ext_vaddr & (tensor.ALIGNMENT - 1)) != 0) return error.UnalignedVirtualAddress;
        if (ext_length != expected_bytes) return error.ExternalLengthMismatch;
        const raw = packer.rawSlice(ext_offset, ext_length);
        const xxh = std.hash.XxHash64.hash(0x9e3779b97f4a7c15, raw);
        return .{
            .name = name,
            .byte_len = ext_length,
            .is_external = true,
            .weight_hash = xxh ^ ext_vaddr,
        };
    } else {
        if (raw_data.len != expected_bytes) return error.InlineLengthMismatch;
        const xxh = std.hash.XxHash64.hash(0x9e3779b97f4a7c15, raw_data);
        return .{
            .name = name,
            .byte_len = @intCast(raw_data.len),
            .is_external = false,
            .weight_hash = xxh,
        };
    }
}

inline fn mixU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

inline fn mixBytes(h: u64, data: []const u8) u64 {
    return mixU64(h, std.hash.Wyhash.hash(0x243f6a8885a308d3, data));
}
