#include "arena.hpp"
#include "ast.hpp"
#include "parser.hpp"
#include "policies.hpp"
#include "rule_trie.hpp"
#include "unifier.hpp"
#include "value.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using namespace rego;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Arena arena;

    StrView data_raw = get_data_json();
    const Value *data_doc = parse_json_value(arena, data_raw.data, data_raw.len);
    if (!data_doc) return 0xDEAD0001ULL;

    PolicyModule mod{};
    RegoParser parser(arena);
    if (!parser.parse(get_policy_rego(), mod)) {
        return 0xDEAD0002ULL;
    }
    if (mod.rules.len < 30) {
        return 0xDEAD0003ULL | mod.rules.len;
    }

    UnifierVM vm(arena, mod, data_doc);
    Vec<StrView> inputs = generate_request_inputs(arena, 220);

    uint64_t allowed_cnt = 0;
    uint64_t denied_cnt = 0;
    uint64_t total_deny_reasons = 0;
    uint64_t total_obligations = 0;
    uint64_t total_headers = 0;
    uint64_t rolling = 0x5245474F12345678ULL;

    StrView h_allow = StrView::from_cstr("allow");
    StrView h_deny = StrView::from_cstr("deny");
    StrView h_ob = StrView::from_cstr("obligations");
    StrView h_hdrs = StrView::from_cstr("response_headers");

    for (uint32_t i = 0; i < inputs.size(); ++i) {
        const Value *in_val = parse_json_value(arena, inputs[i].data, inputs[i].len);
        if (!in_val) return 0xDEAD0010ULL | i;

        vm.reset_for_input(in_val);
        const Value *allow_v = vm.eval_virtual_doc(h_allow);
        const Value *deny_v = vm.eval_virtual_doc(h_deny);
        const Value *ob_v = vm.eval_virtual_doc(h_ob);
        const Value *hdr_v = vm.eval_virtual_doc(h_hdrs);

        bool is_allow = allow_v && allow_v->kind == ValKind::Bool && allow_v->bool_val;
        if (is_allow) allowed_cnt++;
        else denied_cnt++;

        uint64_t deny_n = (deny_v && deny_v->kind == ValKind::Set) ? deny_v->elems.len : 0;
        uint64_t ob_n = (ob_v && ob_v->kind == ValKind::Set) ? ob_v->elems.len : 0;
        uint64_t hdr_n = (hdr_v && hdr_v->kind == ValKind::Object) ? hdr_v->entries.len : 0;

        // Sanity invariant: if allow is true, deny set MUST be empty!
        if (is_allow && deny_n > 0) return 0xBAD00001ULL | i;

        total_deny_reasons += deny_n;
        total_obligations += ob_n;
        total_headers += hdr_n;

        uint64_t tuple[5] = {
            is_allow ? 1ULL : 0ULL,
            deny_v ? deny_v->hash64 : 0ULL,
            ob_v ? ob_v->hash64 : 0ULL,
            hdr_v ? hdr_v->hash64 : 0ULL,
            in_val->hash64
        };
        rolling = XXH64(tuple, sizeof(tuple), rolling);
    }

    const EvalStats &st = vm.stats();
    // Sanity checks: must actually allow some, deny some, prune rules via trie, and backtrack!
    if (allowed_cnt == 0 || denied_cnt == 0 || st.trie.rules_pruned == 0 || st.backtracks == 0) {
        return 0xBAD00002ULL |
               ((allowed_cnt == 0 ? 1ULL : 0ULL) << 8) |
               ((denied_cnt == 0 ? 1ULL : 0ULL) << 9) |
               ((st.trie.rules_pruned == 0 ? 1ULL : 0ULL) << 10) |
               ((st.backtracks == 0 ? 1ULL : 0ULL) << 11);
    }

    uint64_t summary[14] = {
        allowed_cnt,
        denied_cnt,
        total_deny_reasons,
        total_obligations,
        total_headers,
        static_cast<uint64_t>(vm.total_trie_nodes()),
        st.trie.lookups,
        st.trie.rules_dispatched,
        st.trie.rules_pruned,
        st.unify_calls,
        st.backtracks,
        st.frame_pushes,
        st.builtin_calls,
        rolling
    };
    return XXH64(summary, sizeof(summary), 0x0FA9E60ULL);
}
