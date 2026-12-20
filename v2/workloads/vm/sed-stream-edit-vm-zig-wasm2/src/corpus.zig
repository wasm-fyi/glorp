pub const Task = struct {
    script: []const u8,
    input: []const u8,
    quiet: bool,
};

pub const tasks = [_]Task{
    // Task 1: Join backslash-continued config lines via label+N+t loop, strip # comments
    .{
        .quiet = false,
        .script =
        \\/^#/d
        \\:join
        \\/\\$/{
        \\N
        \\s/\\\n[ \t]*/ /
        \\t join
        \\}
        \\s/[ \t][ \t]*/ /g
        ,
        .input =
        \\# Server configuration
        \\listen = 0.0.0.0:8080
        \\routes = /api/v1 \
        \\    /healthz \
        \\    /metrics
        \\# Worker pool
        \\workers = 16 \
        \\    threads=4
        \\timeout_ms = 5000
        \\
        ,
    },
    // Task 2: Log date reformat + hex uppercase transliteration + range deletion
    .{
        .quiet = false,
        .script =
        \\/BEGIN_DEBUG/,/END_DEBUG/d
        \\s/\([0-9][0-9][0-9][0-9]\)-\([0-9][0-9]\)-\([0-9][0-9]\)/\3\/\2\/\1/
        \\y/abcdef/ABCDEF/
        \\1~2s/^/[ODD] /
        ,
        .input =
        \\2026-12-18 id=deadbeef ok
        \\BEGIN_DEBUG
        \\trace=0123abcd
        \\END_DEBUG
        \\2026-12-19 id=cafebabe ok
        \\2026-12-20 id=feedface warn
        \\
        ,
    },
    // Task 3: Reverse lines (tac idiom: 1!G;h;$!d)
    .{
        .quiet = false,
        .script =
        \\1!G
        \\h
        \\$!d
        ,
        .input =
        \\alpha
        \\beta
        \\gamma
        \\delta
        \\epsilon
        \\zeta
        \\
        ,
    },
    // Task 4: Quiet mode (-n) sliding 2-line pair filter with N/P/D
    .{
        .quiet = true,
        .script =
        \\N
        \\s/\([a-z]*\)\n\([0-9][0-9]*\)/\1=\2/p
        \\D
        ,
        .input =
        \\cpu
        \\84
        \\mem
        \\64
        \\disk
        \\512
        \\net
        \\1000
        \\
        ,
    },
};
