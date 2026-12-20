const std = @import("std");
const vr = @import("value_rep.zig");
const crate_io = @import("crate_io.zig");

/// Builds a rich multi-asset OpenUSD 3D scene graph inside a CrateWriter:
///   / (PseudoRoot with upAxis="Y", metersPerUnit=0.01, startTimeCode=1, endTimeCode=48)
///   /World (Xform)
///     /World/Looks (Scope) -> 6 UsdPreviewSurface PBR Materials with Shaders & texture AssetPaths
///     /World/Environment/Terrain (32x32 subdivided heightfield Mesh with points, normals, quad indices)
///     /World/Props/Prop_0..15 (16 Xforms + UV-sphere/torus Meshes with Matrix4d transforms)
///     /World/Rig/Root -> 8 articulated skeleton joints with 16-frame Matrix4d TimeSamples!
pub fn buildProductionUsdScene(gpa: std.mem.Allocator, cw: *crate_io.CrateWriter) !void {
    // PseudoRoot "/" metadata
    const f_up = try cw.tables.internField("upAxis", vr.ValueRep.inlineToken(try cw.tables.internToken("Y")));
    const f_def_prim = try cw.tables.internField("defaultPrim", vr.ValueRep.inlineToken(try cw.tables.internToken("World")));
    const f_mpu = try cw.tables.internField("metersPerUnit", vr.ValueRep.inlineFloat(0.01));
    const f_stc = try cw.tables.internField("startTimeCode", vr.ValueRep.inlineFloat(1.0));
    const f_etc = try cw.tables.internField("endTimeCode", vr.ValueRep.inlineFloat(48.0));
    const f_fps = try cw.tables.internField("framesPerSecond", vr.ValueRep.inlineFloat(24.0));
    const root_fs = try cw.tables.internFieldSet(&.{ f_up, f_def_prim, f_mpu, f_stc, f_etc, f_fps });
    try cw.tables.addSpec(0, root_fs, .pseudo_root);

    // Common reusable fields (demonstrating OpenUSD Field/FieldSet deduplication!)
    const f_spec_def = try cw.tables.internField("specifier", vr.ValueRep.inlineSpecifier(.def));
    const f_type_xform = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("Xform")));
    const f_type_scope = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("Scope")));
    const f_type_mesh = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("Mesh")));
    const f_type_mat = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("Material")));
    const f_type_shader = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("Shader")));
    const f_var_uniform = try cw.tables.internField("variability", vr.ValueRep.inlineVariability(true));
    const f_var_varying = try cw.tables.internField("variability", vr.ValueRep.inlineVariability(false));

    const xform_order_rep = try cw.writeTokenVector(&.{"xformOp:transform"});
    const f_xform_order_default = try cw.tables.internField("default", xform_order_rep);
    const f_type_tok_arr = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("token[]")));
    const f_type_mat4d = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("matrix4d")));
    const f_type_pt3f = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("point3f[]")));
    const f_type_norm3f = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("normal3f[]")));
    const f_type_int_arr = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("int[]")));
    const f_type_color3f = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("color3f")));
    const f_type_float = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("float")));
    const f_type_asset = try cw.tables.internField("typeName", vr.ValueRep.inlineToken(try cw.tables.internToken("asset")));

    // Shared fieldsets reused across many prims & properties
    const fs_xform_prim = try cw.tables.internFieldSet(&.{ f_spec_def, f_type_xform });
    const fs_scope_prim = try cw.tables.internFieldSet(&.{ f_spec_def, f_type_scope });
    const fs_mesh_prim = try cw.tables.internFieldSet(&.{ f_spec_def, f_type_mesh });
    const fs_mat_prim = try cw.tables.internFieldSet(&.{ f_spec_def, f_type_mat });
    const fs_shader_prim = try cw.tables.internFieldSet(&.{ f_spec_def, f_type_shader });
    const fs_xform_order_attr = try cw.tables.internFieldSet(&.{ f_type_tok_arr, f_var_uniform, f_xform_order_default });

    // /World
    const world_p = try cw.tables.addPrimPath(0, "World");
    try cw.tables.addSpec(world_p, fs_xform_prim, .prim);

    // 1. /World/Looks (6 PBR Materials)
    const looks_p = try cw.tables.addPrimPath(world_p, "Looks");
    try cw.tables.addSpec(looks_p, fs_scope_prim, .prim);

    const mat_names = [_][]const u8{ "Granite", "BrushedSteel", "CopperPatina", "WarmOak", "CeramicGlaze", "CarbonWeave" };
    for (mat_names, 0..) |mname, mi| {
        const mp = try cw.tables.addPrimPath(looks_p, mname);
        try cw.tables.addSpec(mp, fs_mat_prim, .prim);

        const sp = try cw.tables.addPrimPath(mp, "PreviewSurface");
        try cw.tables.addSpec(sp, fs_shader_prim, .prim);

        const f_id_val = try cw.tables.internField("default", vr.ValueRep.inlineToken(try cw.tables.internToken("UsdPreviewSurface")));
        const p_id = try cw.tables.addPropertyPath(sp, "info:id");
        try cw.tables.addSpec(p_id, try cw.tables.internFieldSet(&.{ f_var_uniform, f_id_val }), .attribute);

        const col = vr.Vec3f{
            .x = 0.18 + @as(f32, @floatFromInt(mi)) * 0.13,
            .y = 0.72 - @as(f32, @floatFromInt(mi)) * 0.09,
            .z = 0.25 + @as(f32, @floatFromInt((mi * 3) % 6)) * 0.11,
        };
        const col_rep = try cw.writeVec3f(col);
        const f_col = try cw.tables.internField("default", col_rep);
        const p_col = try cw.tables.addPropertyPath(sp, "inputs:diffuseColor");
        try cw.tables.addSpec(p_col, try cw.tables.internFieldSet(&.{ f_type_color3f, f_var_varying, f_col }), .attribute);

        const rough_val = 0.15 + @as(f32, @floatFromInt(mi)) * 0.14;
        const f_rough = try cw.tables.internField("default", vr.ValueRep.inlineFloat(rough_val));
        const p_rough = try cw.tables.addPropertyPath(sp, "inputs:roughness");
        try cw.tables.addSpec(p_rough, try cw.tables.internFieldSet(&.{ f_type_float, f_var_varying, f_rough }), .attribute);

        const metal_val: f32 = if (mi % 2 == 1) 0.92 else 0.05;
        const f_metal = try cw.tables.internField("default", vr.ValueRep.inlineFloat(metal_val));
        const p_metal = try cw.tables.addPropertyPath(sp, "inputs:metallic");
        try cw.tables.addSpec(p_metal, try cw.tables.internFieldSet(&.{ f_type_float, f_var_varying, f_metal }), .attribute);

        const tex_name = try fmtIdx(gpa, "textures/", mi, "_albedo.exr");
        const f_asset = try cw.tables.internField("default", vr.ValueRep.inlineAssetPath(try cw.tables.internToken(tex_name)));
        const p_tex = try cw.tables.addPropertyPath(sp, "inputs:file");
        try cw.tables.addSpec(p_tex, try cw.tables.internFieldSet(&.{ f_type_asset, f_var_uniform, f_asset }), .attribute);
    }

    // 2. /World/Environment/Terrain (32x32 subdivided heightfield mesh = 1,089 verts, 1,024 quads)
    const env_p = try cw.tables.addPrimPath(world_p, "Environment");
    try cw.tables.addSpec(env_p, fs_xform_prim, .prim);

    const terrain_p = try cw.tables.addPrimPath(env_p, "Terrain");
    try cw.tables.addSpec(terrain_p, fs_mesh_prim, .prim);
    try attachTransform(cw, terrain_p, vr.Matrix4d.fromTRS(0.0, -2.5, 0.0, 0.0, 0.15, 1.0, 1.0, 1.0), f_type_mat4d, f_var_varying, fs_xform_order_attr);
    try attachHeightfieldMesh(gpa, cw, terrain_p, 32, 32, f_type_pt3f, f_type_norm3f, f_type_int_arr, f_var_varying);

    // 3. /World/Props (16 procedural prop assemblies with composed Xforms & procedural torus/cylinder meshes)
    const props_p = try cw.tables.addPrimPath(world_p, "Props");
    try cw.tables.addSpec(props_p, fs_xform_prim, .prim);
    try attachTransform(cw, props_p, vr.Matrix4d.fromTRS(10.0, 0.0, -5.0, 0.0, 0.25, 1.0, 1.0, 1.0), f_type_mat4d, f_var_varying, fs_xform_order_attr);

    for (0..16) |pi| {
        const prop_name = try fmtIdx(gpa, "Prop_", pi, "");
        const pp = try cw.tables.addPrimPath(props_p, prop_name);
        try cw.tables.addSpec(pp, fs_xform_prim, .prim);

        const angle = @as(f64, @floatFromInt(pi)) * 0.39269908169872414;
        const rad = 6.0 + @as(f64, @floatFromInt(pi % 4)) * 2.5;
        const mat = vr.Matrix4d.fromTRS(
            @cos(angle) * rad,
            @as(f64, @floatFromInt(pi % 3)) * 1.25,
            @sin(angle) * rad,
            angle * 0.25,
            angle,
            0.8 + @as(f64, @floatFromInt(pi % 5)) * 0.12,
            1.0,
            0.8 + @as(f64, @floatFromInt((pi + 2) % 5)) * 0.12,
        );
        try attachTransform(cw, pp, mat, f_type_mat4d, f_var_varying, fs_xform_order_attr);

        const mesh_p = try cw.tables.addPrimPath(pp, "Geom");
        try cw.tables.addSpec(mesh_p, fs_mesh_prim, .prim);
        try attachTorusMesh(gpa, cw, mesh_p, 12, 8, 1.2 + @as(f32, @floatFromInt(pi % 4)) * 0.2, 0.35, f_type_pt3f, f_type_norm3f, f_type_int_arr, f_var_varying);

        // Record material binding string metadata
        const bind_str = try fmtIdx(gpa, "/World/Looks/", pi % 6, "");
        const sidx = try cw.tables.internString(bind_str);
        const f_bind = try cw.tables.internField("targetPaths", vr.ValueRep.inlineString(sidx));
        const p_rel = try cw.tables.addPropertyPath(mesh_p, "material:binding");
        try cw.tables.addSpec(p_rel, try cw.tables.internFieldSet(&.{f_bind}), .relationship);
    }

    // 4. /World/Rig (Articulated 8-joint hierarchy with 16-frame Matrix4d TimeSamples!)
    const rig_p = try cw.tables.addPrimPath(world_p, "Rig");
    try cw.tables.addSpec(rig_p, fs_xform_prim, .prim);

    var parent_joint = rig_p;
    for (0..8) |ji| {
        const jname = try fmtIdx(gpa, "Joint_", ji, "");
        const jp = try cw.tables.addPrimPath(parent_joint, jname);
        try cw.tables.addSpec(jp, fs_xform_prim, .prim);

        const p_order = try cw.tables.addPropertyPath(jp, "xformOpOrder");
        try cw.tables.addSpec(p_order, fs_xform_order_attr, .attribute);

        var times: [16]f64 = undefined;
        var reps: [16]vr.ValueRep = undefined;
        for (0..16) |ti| {
            const tc = @as(f64, @floatFromInt(ti * 3 + 1));
            times[ti] = tc;
            const phase = tc * 0.13 + @as(f64, @floatFromInt(ji)) * 0.4;
            const jmat = vr.Matrix4d.fromTRS(
                0.0,
                1.5,
                0.0,
                @sin(phase) * 0.35,
                @cos(phase * 0.7) * 0.25,
                1.0,
                1.0,
                1.0,
            );
            reps[ti] = try cw.writeMatrix4d(jmat);
        }
        const ts_rep = try cw.writeTimeSamples(&times, &reps);
        const f_ts = try cw.tables.internField("timeSamples", ts_rep);
        const p_xf = try cw.tables.addPropertyPath(jp, "xformOp:transform");
        try cw.tables.addSpec(p_xf, try cw.tables.internFieldSet(&.{ f_type_mat4d, f_var_varying, f_ts }), .attribute);

        if (ji == 7) {
            const end_mesh = try cw.tables.addPrimPath(jp, "EndEffector");
            try cw.tables.addSpec(end_mesh, fs_mesh_prim, .prim);
            try attachTorusMesh(gpa, cw, end_mesh, 16, 10, 0.8, 0.2, f_type_pt3f, f_type_norm3f, f_type_int_arr, f_var_varying);
        }
        parent_joint = jp;
    }
}

fn attachTransform(
    cw: *crate_io.CrateWriter,
    prim_p: u32,
    mat: vr.Matrix4d,
    f_type_mat4d: u32,
    f_var_varying: u32,
    fs_xform_order_attr: u32,
) !void {
    const p_order = try cw.tables.addPropertyPath(prim_p, "xformOpOrder");
    try cw.tables.addSpec(p_order, fs_xform_order_attr, .attribute);

    const mrep = try cw.writeMatrix4d(mat);
    const f_m = try cw.tables.internField("default", mrep);
    const p_xf = try cw.tables.addPropertyPath(prim_p, "xformOp:transform");
    try cw.tables.addSpec(p_xf, try cw.tables.internFieldSet(&.{ f_type_mat4d, f_var_varying, f_m }), .attribute);
}

fn attachHeightfieldMesh(
    gpa: std.mem.Allocator,
    cw: *crate_io.CrateWriter,
    mesh_p: u32,
    nx: usize,
    nz: usize,
    f_type_pt3f: u32,
    f_type_norm3f: u32,
    f_type_int_arr: u32,
    f_var_varying: u32,
) !void {
    const vx = nx + 1;
    const vz = nz + 1;
    const pts = try gpa.alloc(vr.Vec3f, vx * vz);
    const norms = try gpa.alloc(vr.Vec3f, vx * vz);

    for (0..vz) |z| {
        for (0..vx) |x| {
            const fx = (@as(f32, @floatFromInt(x)) - @as(f32, @floatFromInt(nx)) * 0.5) * 0.75;
            const fz = (@as(f32, @floatFromInt(z)) - @as(f32, @floatFromInt(nz)) * 0.5) * 0.75;
            const h = @sin(fx * 0.35) * @cos(fz * 0.35) * 1.8 + @sin((fx + fz) * 0.18) * 0.7;
            const dhdx = 0.35 * @cos(fx * 0.35) * @cos(fz * 0.35) * 1.8 + 0.18 * @cos((fx + fz) * 0.18) * 0.7;
            const dhdz = -0.35 * @sin(fx * 0.35) * @sin(fz * 0.35) * 1.8 + 0.18 * @cos((fx + fz) * 0.18) * 0.7;
            const inv_len = 1.0 / @sqrt(dhdx * dhdx + 1.0 + dhdz * dhdz);

            const idx = z * vx + x;
            pts[idx] = .{ .x = fx, .y = h, .z = fz };
            norms[idx] = .{ .x = -dhdx * inv_len, .y = inv_len, .z = -dhdz * inv_len };
        }
    }

    const nquads = nx * nz;
    const counts = try gpa.alloc(i32, nquads);
    const indices = try gpa.alloc(i32, nquads * 4);
    var qi: usize = 0;
    for (0..nz) |z| {
        for (0..nx) |x| {
            counts[qi] = 4;
            const v0: i32 = @intCast(z * vx + x);
            const v1: i32 = @intCast(z * vx + x + 1);
            const v2: i32 = @intCast((z + 1) * vx + x + 1);
            const v3: i32 = @intCast((z + 1) * vx + x);
            indices[qi * 4 + 0] = v0;
            indices[qi * 4 + 1] = v1;
            indices[qi * 4 + 2] = v2;
            indices[qi * 4 + 3] = v3;
            qi += 1;
        }
    }

    const p_pts = try cw.tables.addPropertyPath(mesh_p, "points");
    const f_pts = try cw.tables.internField("default", try cw.writeVec3fArray(pts));
    try cw.tables.addSpec(p_pts, try cw.tables.internFieldSet(&.{ f_type_pt3f, f_var_varying, f_pts }), .attribute);

    const p_norms = try cw.tables.addPropertyPath(mesh_p, "normals");
    const f_norms = try cw.tables.internField("default", try cw.writeVec3fArray(norms));
    try cw.tables.addSpec(p_norms, try cw.tables.internFieldSet(&.{ f_type_norm3f, f_var_varying, f_norms }), .attribute);

    const p_cnt = try cw.tables.addPropertyPath(mesh_p, "faceVertexCounts");
    const f_cnt = try cw.tables.internField("default", try cw.writeIntArray(counts));
    try cw.tables.addSpec(p_cnt, try cw.tables.internFieldSet(&.{ f_type_int_arr, f_var_varying, f_cnt }), .attribute);

    const p_idx = try cw.tables.addPropertyPath(mesh_p, "faceVertexIndices");
    const f_idx = try cw.tables.internField("default", try cw.writeIntArray(indices));
    try cw.tables.addSpec(p_idx, try cw.tables.internFieldSet(&.{ f_type_int_arr, f_var_varying, f_idx }), .attribute);
}

fn attachTorusMesh(
    gpa: std.mem.Allocator,
    cw: *crate_io.CrateWriter,
    mesh_p: u32,
    seg_u: usize,
    seg_v: usize,
    major_r: f32,
    minor_r: f32,
    f_type_pt3f: u32,
    f_type_norm3f: u32,
    f_type_int_arr: u32,
    f_var_varying: u32,
) !void {
    const nverts = seg_u * seg_v;
    const pts = try gpa.alloc(vr.Vec3f, nverts);
    const norms = try gpa.alloc(vr.Vec3f, nverts);
    const two_pi: f32 = 6.283185307179586;

    for (0..seg_u) |u| {
        const theta = (@as(f32, @floatFromInt(u)) / @as(f32, @floatFromInt(seg_u))) * two_pi;
        const ct = @cos(theta);
        const st = @sin(theta);
        for (0..seg_v) |v| {
            const phi = (@as(f32, @floatFromInt(v)) / @as(f32, @floatFromInt(seg_v))) * two_pi;
            const cp = @cos(phi);
            const sp = @sin(phi);
            const r = major_r + minor_r * cp;
            const idx = u * seg_v + v;
            pts[idx] = .{ .x = r * ct, .y = minor_r * sp, .z = r * st };
            norms[idx] = .{ .x = cp * ct, .y = sp, .z = cp * st };
        }
    }

    const counts = try gpa.alloc(i32, nverts);
    const indices = try gpa.alloc(i32, nverts * 4);
    var qi: usize = 0;
    for (0..seg_u) |u| {
        const u_next = (u + 1) % seg_u;
        for (0..seg_v) |v| {
            const v_next = (v + 1) % seg_v;
            counts[qi] = 4;
            indices[qi * 4 + 0] = @intCast(u * seg_v + v);
            indices[qi * 4 + 1] = @intCast(u_next * seg_v + v);
            indices[qi * 4 + 2] = @intCast(u_next * seg_v + v_next);
            indices[qi * 4 + 3] = @intCast(u * seg_v + v_next);
            qi += 1;
        }
    }

    const p_pts = try cw.tables.addPropertyPath(mesh_p, "points");
    const f_pts = try cw.tables.internField("default", try cw.writeVec3fArray(pts));
    try cw.tables.addSpec(p_pts, try cw.tables.internFieldSet(&.{ f_type_pt3f, f_var_varying, f_pts }), .attribute);

    const p_norms = try cw.tables.addPropertyPath(mesh_p, "normals");
    const f_norms = try cw.tables.internField("default", try cw.writeVec3fArray(norms));
    try cw.tables.addSpec(p_norms, try cw.tables.internFieldSet(&.{ f_type_norm3f, f_var_varying, f_norms }), .attribute);

    const p_cnt = try cw.tables.addPropertyPath(mesh_p, "faceVertexCounts");
    const f_cnt = try cw.tables.internField("default", try cw.writeIntArray(counts));
    try cw.tables.addSpec(p_cnt, try cw.tables.internFieldSet(&.{ f_type_int_arr, f_var_varying, f_cnt }), .attribute);

    const p_idx = try cw.tables.addPropertyPath(mesh_p, "faceVertexIndices");
    const f_idx = try cw.tables.internField("default", try cw.writeIntArray(indices));
    try cw.tables.addSpec(p_idx, try cw.tables.internFieldSet(&.{ f_type_int_arr, f_var_varying, f_idx }), .attribute);
}

fn fmtIdx(gpa: std.mem.Allocator, prefix: []const u8, idx: usize, suffix: []const u8) ![]const u8 {
    var tmp: [64]u8 = undefined;
    var pos: usize = 0;
    @memcpy(tmp[pos .. pos + prefix.len], prefix);
    pos += prefix.len;

    var num_buf: [20]u8 = undefined;
    var v = idx;
    var nstart: usize = 20;
    if (v == 0) {
        nstart = 19;
        num_buf[19] = '0';
    } else {
        while (v > 0) {
            nstart -= 1;
            num_buf[nstart] = '0' + @as(u8, @intCast(v % 10));
            v /= 10;
        }
    }
    const ns = num_buf[nstart..20];
    @memcpy(tmp[pos .. pos + ns.len], ns);
    pos += ns.len;
    @memcpy(tmp[pos .. pos + suffix.len], suffix);
    pos += suffix.len;
    return try gpa.dupe(u8, tmp[0..pos]);
}
