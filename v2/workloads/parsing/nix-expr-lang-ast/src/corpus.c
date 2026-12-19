#include "nix.h"

static const char *NIX_CORPUS[] = {
    // 0: Nixpkgs-style derivation with rec, inherit, indented script & antiquotations
    "let\n"
    "  pkgs = rec {\n"
    "    stdenv = { cc = \"clang\"; sys = \"wasm32\"; };\n"
    "    zlib = { pname = \"zlib\"; version = \"1.3.1\"; out = \"/nix/store/zlib-${version}\"; };\n"
    "    mkDerivation = { pname, version, buildInputs ? [], ... }@args:\n"
    "      rec {\n"
    "        name = \"${pname}-${version}\";\n"
    "        inherit pname version;\n"
    "        inherit (stdenv) cc sys;\n"
    "        deps = map (d: d.out) buildInputs;\n"
    "        buildScript = ''\n"
    "          echo \"building ${name} with ${cc}\"\n"
    "          export PREFIX=''/nix/store/${name}\n"
    "          ''${CC} -O3 ./src/main.c\n"
    "        '';\n"
    "      };\n"
    "  };\n"
    "in\n"
    "  with pkgs;\n"
    "  assert stdenv.cc == \"clang\";\n"
    "  mkDerivation {\n"
    "    pname = \"glorp-cli\";\n"
    "    version = \"2.4.0\";\n"
    "    buildInputs = [ zlib ];\n"
    "    extra = ./patches/wasm.patch;\n"
    "  }\n",

    // 1: Flake-like overlay + recursive attrset + dynamic attrpaths + update (//) + hasAttr (?)
    "let\n"
    "  base = rec {\n"
    "    ver = 42;\n"
    "    tag = \"v${toString ver}\";\n"
    "    scores = [ 10 20 30 40 ];\n"
    "    bonus = builtins.floor 12.75 + builtins.ceil 3.2;\n"
    "  };\n"
    "  overlay = self: super: {\n"
    "    ver = super.ver + 8;\n"
    "    \"dyn-${super.tag}\" = (super.scores ++ [ 50 60 ]);\n"
    "    hasBonus = super ? bonus;\n"
    "    missing = super.nested.missing or \"fallback\";\n"
    "  };\n"
    "  merged = base // (overlay merged base);\n"
    "in {\n"
    "  names = builtins.attrNames merged;\n"
    "  len = builtins.length merged.\"dyn-v42\";\n"
    "  inherit (merged) hasBonus missing;\n"
    "  headVal = builtins.head (builtins.filter (x: x > 25) merged.\"dyn-v42\");\n"
    "}\n",

    // 2: Path antiquotations, search paths, nested ${...} in attrpaths and strings
    "let\n"
    "  root = ./modules;\n"
    "  cfg = rec {\n"
    "    tier = \"v2\";\n"
    "    lang = \"c\";\n"
    "    targetPath = ./workloads/${tier}/${\"parsing-${lang}\"}/default.nix;\n"
    "    nixpkgs = <nixpkgs/lib>;\n"
    "    flags = if tier == \"v2\" && lang != \"wat\" then [ \"-O3\" \"-msign-ext\" ] else [ \"-O0\" ];\n"
    "  };\n"
    "in cfg // { count = builtins.length cfg.flags; }\n"
};

uint32_t nix_corpus_count(void) {
    return (uint32_t)(sizeof(NIX_CORPUS) / sizeof(NIX_CORPUS[0]));
}

const char *nix_get_corpus(uint32_t idx, uint32_t *out_len) {
    const char *s = NIX_CORPUS[idx % nix_corpus_count()];
    *out_len = (uint32_t)strlen(s);
    return s;
}

static uint32_t append_s(char *buf, uint32_t pos, uint32_t cap, const char *s) {
    uint32_t n = (uint32_t)strlen(s);
    if (pos + n > cap) return pos;
    memcpy(buf + pos, s, n);
    return pos + n;
}

static uint32_t append_u(char *buf, uint32_t pos, uint32_t cap, uint32_t v) {
    char tmp[16];
    int n = 0;
    if (v == 0) tmp[n++] = '0';
    else { while (v > 0) { tmp[n++] = (char)('0' + (v % 10)); v /= 10; } }
    for (int i = n - 1; i >= 0 && pos < cap; i--) buf[pos++] = tmp[i];
    return pos;
}

const char *nix_build_procedural(uint32_t seed, uint32_t *out_len) {
    const uint32_t CAP = 8192;
    char *buf = (char *)glorp_malloc(CAP);
    uint32_t pos = 0;

    pos = append_s(buf, pos, CAP, "let\n  env = rec {\n    base = ");
    pos = append_u(buf, pos, CAP, 10 + (seed & 31));
    pos = append_s(buf, pos, CAP, ";\n    mult = ");
    pos = append_u(buf, pos, CAP, 2 + ((seed >> 2) & 7));
    pos = append_s(buf, pos, CAP, ";\n    items = [ ");
    for (uint32_t i = 0; i < 8; i++) {
        pos = append_u(buf, pos, CAP, ((seed + i) * 7) % 50);
        pos = append_s(buf, pos, CAP, " ");
    }
    pos = append_s(buf, pos, CAP, "];\n");
    for (uint32_t i = 0; i < 6; i++) {
        pos = append_s(buf, pos, CAP, "    k");
        pos = append_u(buf, pos, CAP, i);
        pos = append_s(buf, pos, CAP, " = \"node-${toString (base + ");
        pos = append_u(buf, pos, CAP, i * 3);
        pos = append_s(buf, pos, CAP, ")}\";\n");
    }
    pos = append_s(buf, pos, CAP, "  };\n  fn = { a, b ? 5, ... }@self: rec {\n");
    pos = append_s(buf, pos, CAP, "    sum = a + b + env.base;\n");
    pos = append_s(buf, pos, CAP, "    scaled = builtins.map (x: x * env.mult) env.items;\n");
    pos = append_s(buf, pos, CAP, "    filtered = builtins.filter (x: x > 20) scaled;\n");
    pos = append_s(buf, pos, CAP, "    script = ''\n      run --seed=");
    pos = append_u(buf, pos, CAP, seed);
    pos = append_s(buf, pos, CAP, " --tag=${env.k0}\n    '';\n");
    pos = append_s(buf, pos, CAP, "    inherit (env) k1 k2;\n  };\nin\n  with env;\n  (fn { a = mult * 4; }) // { hasK0 = env ? k0; }\n");

    buf[pos] = '\0';
    *out_len = pos;
    return buf;
}
