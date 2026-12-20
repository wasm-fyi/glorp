const std = @import("std");
const getopt = @import("getopt.zig");

const HasArg = getopt.HasArg;
const Option = getopt.Option;
const SubcommandSpec = getopt.SubcommandSpec;

fn fnvUpdate(h: u64, bytes: []const u8) u64 {
    var hash = h;
    for (bytes) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    return hash;
}

fn fnvUpdateU64(h: u64, v: u64) u64 {
    var hash = h;
    var x = v;
    var k: usize = 0;
    while (k < 8) : (k += 1) {
        hash ^= (x & 0xff);
        hash *%= 1099511628211;
        x >>= 8;
    }
    return hash;
}

fn hashParseResult(h_in: u64, r: *const getopt.ParseResult) u64 {
    var h = h_in;
    h = fnvUpdateU64(h, @intFromEnum(r.status));
    h = fnvUpdateU64(h, r.flags_mask);
    h = fnvUpdateU64(h, @intFromBool(r.saw_double_dash));
    h = fnvUpdateU64(h, r.opt_count);
    for (r.opts[0..r.opt_count]) |o| {
        h = fnvUpdateU64(h, o.val);
        h = fnvUpdateU64(h, @intFromBool(o.is_long));
        h = fnvUpdateU64(h, @intFromBool(o.has_arg_val));
        h = fnvUpdate(h, o.arg);
    }
    h = fnvUpdateU64(h, r.pos_count);
    for (r.positionals[0..r.pos_count]) |p| {
        h = fnvUpdateU64(h, p.len);
        h = fnvUpdate(h, p);
    }
    h = fnvUpdate(h, r.err_token);
    return h;
}

const tar_opts = [_]Option{
    .{ .long_name = "create", .short_name = 'c', .has_arg = .no_argument, .val = 'c', .flag_bit = 1 << 0 },
    .{ .long_name = "extract", .short_name = 'x', .has_arg = .no_argument, .val = 'x', .flag_bit = 1 << 1 },
    .{ .long_name = "gzip", .short_name = 'z', .has_arg = .no_argument, .val = 'z', .flag_bit = 1 << 2 },
    .{ .long_name = "verbose", .short_name = 'v', .has_arg = .no_argument, .val = 'v', .flag_bit = 1 << 3 },
    .{ .long_name = "version", .short_name = 'V', .has_arg = .no_argument, .val = 'V', .flag_bit = 1 << 4 },
    .{ .long_name = "file", .short_name = 'f', .has_arg = .required_argument, .val = 'f', .flag_bit = 1 << 5 },
    .{ .long_name = "directory", .short_name = 'C', .has_arg = .required_argument, .val = 'C', .flag_bit = 1 << 6 },
    .{ .long_name = "exclude", .short_name = 0, .has_arg = .required_argument, .val = 300, .flag_bit = 1 << 7 },
    .{ .long_name = "exclude-caches", .short_name = 0, .has_arg = .no_argument, .val = 301, .flag_bit = 1 << 8 },
    .{ .long_name = "color", .short_name = 0, .has_arg = .optional_argument, .val = 302, .flag_bit = 1 << 9 },
};

const global_cli_opts = [_]Option{
    .{ .long_name = "verbose", .short_name = 'v', .has_arg = .no_argument, .val = 'v', .flag_bit = 1 << 0 },
    .{ .long_name = "quiet", .short_name = 'q', .has_arg = .no_argument, .val = 'q', .flag_bit = 1 << 1 },
    .{ .long_name = "config", .short_name = 'c', .has_arg = .required_argument, .val = 'c', .flag_bit = 1 << 2 },
    .{ .long_name = "profile", .short_name = 'p', .has_arg = .required_argument, .val = 'p', .flag_bit = 1 << 3 },
};

const build_opts = [_]Option{
    .{ .long_name = "release", .short_name = 'r', .has_arg = .no_argument, .val = 'r', .flag_bit = 1 << 0 },
    .{ .long_name = "target", .short_name = 't', .has_arg = .required_argument, .val = 't', .flag_bit = 1 << 1 },
    .{ .long_name = "jobs", .short_name = 'j', .has_arg = .required_argument, .val = 'j', .flag_bit = 1 << 2 },
    .{ .long_name = "output", .short_name = 'o', .has_arg = .required_argument, .val = 'o', .flag_bit = 1 << 3 },
    .{ .long_name = "outfile", .short_name = 0, .has_arg = .required_argument, .val = 401, .flag_bit = 1 << 4 },
    .{ .long_name = "emit", .short_name = 0, .has_arg = .optional_argument, .val = 402, .flag_bit = 1 << 5 },
};

const deploy_opts = [_]Option{
    .{ .long_name = "dry-run", .short_name = 'n', .has_arg = .no_argument, .val = 'n', .flag_bit = 1 << 0 },
    .{ .long_name = "env", .short_name = 'e', .has_arg = .required_argument, .val = 'e', .flag_bit = 1 << 1 },
    .{ .long_name = "force", .short_name = 'f', .has_arg = .no_argument, .val = 'f', .flag_bit = 1 << 2 },
    .{ .long_name = "tag", .short_name = 'T', .has_arg = .required_argument, .val = 'T', .flag_bit = 1 << 3 },
};

const subcommands = [_]SubcommandSpec{
    .{ .name = "build", .id = 1, .options = &build_opts },
    .{ .name = "deploy", .id = 2, .options = &deploy_opts },
};

const tar_case_1 = [_][]const u8{ "tar", "-xzf", "bundle.tar.gz", "-C", "/tmp/out", "--exclude=*.o", "src/", "docs/" };
const tar_case_2 = [_][]const u8{ "tar", "-czvfarchive.tgz", "--verb", "--color=always", "--", "--not-a-flag", "-x", "-" };
const tar_case_3 = [_][]const u8{ "tar", "--ex", "foo" }; // ambiguous: --exclude vs --exclude-caches
const tar_case_4 = [_][]const u8{ "tar", "--ver", "a.tar" }; // ambiguous: --verbose vs --version
const tar_case_5 = [_][]const u8{ "tar", "--verbose=1" }; // unexpected arg
const tar_case_6 = [_][]const u8{ "tar", "-xzf" }; // missing arg for -f
const tar_case_7 = [_][]const u8{ "tar", "-x", "-f-", "--excl=*.tmp", "--color", "input.tgz" }; // unambiguous prefix --excl -> --exclude, -f- attached
const tar_case_8 = [_][]const u8{ "tar", "-q", "file" }; // unknown short -q

const tar_cases = [_][]const []const u8{
    &tar_case_1,
    &tar_case_2,
    &tar_case_3,
    &tar_case_4,
    &tar_case_5,
    &tar_case_6,
    &tar_case_7,
    &tar_case_8,
};

const sub_case_1 = [_][]const u8{ "glorp", "-v", "--config=/etc/glorp.toml", "build", "-rj8", "--target=wasm32", "src/main.zig", "--output", "out.wasm" };
const sub_case_2 = [_][]const u8{ "glorp", "-q", "-p", "prod", "deploy", "--dry", "-eproduction", "-f", "--", "-weird-file" };
const sub_case_3 = [_][]const u8{ "glorp", "build", "--out=a.wasm" }; // ambiguous --output vs --outfile
const sub_case_4 = [_][]const u8{ "glorp", "-v", "build", "--emit=llvm-ir", "--emit", "-j", "16", "app.zig" };
const sub_case_5 = [_][]const u8{ "glorp", "-v", "unknowncmd", "-x" };
const sub_case_6 = [_][]const u8{ "glorp", "--unknown-global", "build" };
const sub_case_7 = [_][]const u8{ "glorp", "-c", "a.cfg", "deploy", "-T" }; // missing arg for -T

const sub_cases = [_][]const []const u8{
    &sub_case_1,
    &sub_case_2,
    &sub_case_3,
    &sub_case_4,
    &sub_case_5,
    &sub_case_6,
    &sub_case_7,
};

export fn benchmark() u64 {
    var h: u64 = 14695981039346656037;
    var iter: usize = 0;
    while (iter < 250) : (iter += 1) {
        for (tar_cases) |argv| {
            const r = getopt.parseArgv(&tar_opts, argv, 1, .gnu_permute);
            h = hashParseResult(h, &r);
        }
        for (sub_cases) |argv| {
            const rr = getopt.routeSubcommand(&global_cli_opts, &subcommands, argv);
            h = fnvUpdateU64(h, @intFromEnum(rr.status));
            h = fnvUpdateU64(h, rr.subcommand_id);
            h = hashParseResult(h, &rr.global);
            h = hashParseResult(h, &rr.sub);
        }
    }
    return h;
}
