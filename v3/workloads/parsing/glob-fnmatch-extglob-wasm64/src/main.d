module main;

import fnmatch;
import gitignore;

@nogc nothrow:

extern(C) void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*) dst;
    ubyte v = cast(ubyte) c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*) dst;
    const(ubyte)* s = cast(const(ubyte)*) src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private ulong fnv64(ulong h, ulong v) {
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xff);
        h *= 1099511628211UL;
        v >>= 8;
    }
    return h;
}

struct GlobCase {
    const(char)[] pat;
    const(char)[] str;
    uint flags;
}

struct PathEntry {
    const(char)[] path;
    bool isDir;
}

private immutable GlobCase[] GLOB_CASES = [
    GlobCase("*.tar.gz", "archive.tar.gz", FNM_PATHNAME),
    GlobCase("src/*.d", "src/main.d", FNM_PATHNAME),
    GlobCase("src/*.d", "src/sub/main.d", FNM_PATHNAME),
    GlobCase("src/*.d", "src/sub/main.d", 0),
    GlobCase("[[:alpha:]][[:digit:]]_[a-zA-Z].log", "a7_Q.log", 0),
    GlobCase("[[:alpha:]][[:digit:]]_[a-zA-Z].log", "97_Q.log", 0),
    GlobCase("[!0-9][[:xdigit:]][[:xdigit:]].hex", "kF9.hex", 0),
    GlobCase("[!0-9][[:xdigit:]][[:xdigit:]].hex", "4F9.hex", 0),
    GlobCase("*.c", ".hidden.c", FNM_PERIOD),
    GlobCase(".*.c", ".hidden.c", FNM_PERIOD),
    GlobCase("FOO_*.TXT", "foo_bar.txt", FNM_CASEFOLD),
    GlobCase("*\\**.txt", "a*b.txt", 0),
    GlobCase("*\\**.txt", "a*b.txt", FNM_NOESCAPE),
    GlobCase("@(foo|bar)+([[:digit:]]).@(c|h)", "bar42.h", FNM_EXTMATCH),
    GlobCase("@(foo|bar)+([[:digit:]]).@(c|h)", "baz42.h", FNM_EXTMATCH),
    GlobCase("!(*.tmp|*.bak)", "report.pdf", FNM_EXTMATCH | FNM_PATHNAME),
    GlobCase("!(*.tmp|*.bak)", "cache.tmp", FNM_EXTMATCH | FNM_PATHNAME),
    GlobCase("?(pre-)core*(+([a-z])).o", "coreabc.o", FNM_EXTMATCH),
];

private immutable const(char)[][] GITIGNORE_LINES = [
    "# Build outputs & temp artifacts",
    "*.o",
    "*.obj",
    "build/",
    "/dist/",
    "**/temp/**/*.log",
    "!**/temp/**/keep.log",
    "logs/**",
    "!logs/critical.log",
    "*.env*",
    "!.env.example",
    "docs/**/draft-[[:digit:]][[:digit:]].md",
    "\\#notes.txt",
    "trailing\\ ",
    "src/**/gen/*.c",
    "!src/core/gen/init.c",
    "cache/[!a-f]*.bin",
];

private immutable PathEntry[] TREE_PATHS = [
    PathEntry("src/main.d", false),
    PathEntry("src/main.o", false),
    PathEntry("build/out.wasm", false),
    PathEntry("build", true),
    PathEntry("src/build/helper.d", false),
    PathEntry("dist/bundle.js", false),
    PathEntry("pkg/dist/bundle.js", false),
    PathEntry("a/b/temp/x/y/run.log", false),
    PathEntry("a/b/temp/x/y/keep.log", false),
    PathEntry("logs/app.log", false),
    PathEntry("logs/critical.log", false),
    PathEntry(".env", false),
    PathEntry(".env.local", false),
    PathEntry(".env.example", false),
    PathEntry("docs/arch/v2/draft-04.md", false),
    PathEntry("docs/arch/v2/draft-ab.md", false),
    PathEntry("#notes.txt", false),
    PathEntry("trailing ", false),
    PathEntry("src/core/gen/table.c", false),
    PathEntry("src/core/gen/init.c", false),
    PathEntry("cache/z99.bin", false),
    PathEntry("cache/a01.bin", false),
];

extern(C) ulong benchmark() {
    IgnoreRule[32] rules;
    size_t ruleCount = 0;
    for (size_t i = 0; i < GITIGNORE_LINES.length; i++) {
        IgnoreRule r = parseIgnoreLine(GITIGNORE_LINES[i]);
        if (r.valid && ruleCount < rules.length) {
            rules[ruleCount++] = r;
        }
    }

    ulong h = 14695981039346656037UL;
    for (int iter = 0; iter < 400; iter++) {
        for (size_t i = 0; i < GLOB_CASES.length; i++) {
            bool m = fnmatchGlob(GLOB_CASES[i].pat, GLOB_CASES[i].str, GLOB_CASES[i].flags);
            h = fnv64(h, m ? 1 : 0);
        }
        for (size_t i = 0; i < TREE_PATHS.length; i++) {
            IgnoreOutcome res = evaluateGitignore(rules[0 .. ruleCount], TREE_PATHS[i].path, TREE_PATHS[i].isDir);
            h = fnv64(h, res.ignored ? 1 : 0);
            h = fnv64(h, cast(ulong)(res.lastRuleIdx + 2));
        }
    }
    return h;
}
