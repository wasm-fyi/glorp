const std = @import("std");
const lex = @import("lexer.zig");
const ast_mod = @import("ast.zig");
const parser_mod = @import("parser.zig");
const scope_mod = @import("scope.zig");
const corpus = @import("corpus.zig");

const Token = lex.Token;
const AstPool = ast_mod.AstPool;
const Parser = parser_mod.Parser;
const ScopeAnalyzer = scope_mod.ScopeAnalyzer;

// Static zero-init `.bss` workspace (keeps out.wasm compact under ReleaseSmall & 100% idempotent!)
var tok_buf: [lex.MAX_TOKENS]Token = undefined;
var ast_pool: AstPool = undefined;
var analyzer: ScopeAnalyzer = undefined;

const ModuleResult = struct {
    pstats: parser_mod.ParseStats,
    sstats: scope_mod.ScopeStats,
    nodes: u32,
};

fn processModule(src: []const u8, hasher: *std.hash.Fnv1a_64) ModuleResult {
    const tok_count = lex.tokenize(src, &tok_buf);
    ast_pool.reset();

    var parser = Parser.init(src, tok_buf[0 .. tok_count + 1], &ast_pool);
    const root = parser.parseProgram();

    analyzer.reset(src, &ast_pool);
    analyzer.analyzeProgram(root);

    // Fold parser & scope metrics + full structural AST into FNV-1a checksum
    const stats_words = [_]u32{
        @intCast(tok_count),
        @intCast(ast_pool.node_len),
        parser.stats.asi_inserted,
        parser.stats.asi_restricted_breaks,
        parser.stats.arrows_parsed,
        parser.stats.classes_parsed,
        parser.stats.destructurings,
        parser.stats.templates_parsed,
        parser.stats.errors,
        analyzer.stats.scopes_created,
        analyzer.stats.bindings_declared,
        analyzer.stats.hoisted_vars,
        analyzer.stats.hoisted_funcs,
        analyzer.stats.hoist_conflicts,
        analyzer.stats.tdz_violations,
        analyzer.stats.const_reassignments,
        analyzer.stats.closure_captures,
        analyzer.stats.shadow_count,
        analyzer.stats.global_refs,
    };
    var buf: [4]u8 = undefined;
    for (stats_words) |w| {
        std.mem.writeInt(u32, &buf, w, .little);
        hasher.update(&buf);
    }
    ast_pool.hashTree(root, hasher);

    return .{
        .pstats = parser.stats,
        .sstats = analyzer.stats,
        .nodes = @intCast(ast_pool.node_len),
    };
}

pub export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();

    // Run 6 full parse + scope/hoist analysis rounds across all 4 ECMAScript modules
    for (0..6) |_| {
        const r1 = processModule(corpus.MOD_CLASSES_ASI, &hasher);
        if (r1.pstats.errors != 0 or r1.pstats.classes_parsed != 2 or r1.pstats.asi_inserted < 20 or r1.pstats.destructurings < 3) {
            return 0xDEAD_E501;
        }

        const r2 = processModule(corpus.MOD_ARROWS_DESTRUCT, &hasher);
        if (r2.pstats.errors != 0 or r2.pstats.arrows_parsed < 7 or r2.pstats.destructurings < 6 or r2.pstats.templates_parsed < 2) {
            return 0xDEAD_E502;
        }
        if (r2.sstats.closure_captures < 4) {
            return 0xDEAD_E503;
        }

        const r3 = processModule(corpus.MOD_ASI_PRATT, &hasher);
        // Must have 0 parse errors and detect restricted production ASI breaks (`return\n`, `a\n ++b`, `continue\n outer`)
        if (r3.pstats.errors != 0 or r3.pstats.asi_inserted < 15 or r3.pstats.asi_restricted_breaks < 3) {
            return 0xDEAD_E504;
        }

        const r4 = processModule(corpus.MOD_SCOPE_HOIST, &hasher);
        // Must parse cleanly and detect all 3 intentional scope diagnostics + closure captures + shadowing!
        if (r4.pstats.errors != 0) return 0xDEAD_E505;
        if (r4.sstats.hoist_conflicts < 1) return 0xDEAD_E506;
        if (r4.sstats.tdz_violations < 1) return 0xDEAD_E507;
        if (r4.sstats.const_reassignments < 1) return 0xDEAD_E508;
        if (r4.sstats.closure_captures < 2 or r4.sstats.shadow_count < 1) return 0xDEAD_E509;
    }

    return hasher.final();
}
