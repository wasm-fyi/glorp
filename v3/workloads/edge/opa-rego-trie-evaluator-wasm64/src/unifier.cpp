#include "unifier.hpp"
#include "re.h"

namespace rego {

namespace {

bool parse_ipv4(StrView s, uint32_t &out_ip) {
    uint32_t ip = 0;
    int octets = 0;
    uint32_t i = 0;
    while (i < s.len) {
        if (octets >= 4) return false;
        uint32_t v = 0;
        uint32_t start = i;
        while (i < s.len && s.data[i] >= '0' && s.data[i] <= '9') {
            v = v * 10 + static_cast<uint32_t>(s.data[i] - '0');
            if (v > 255) return false;
            i++;
        }
        if (i == start) return false;
        ip = (ip << 8) | v;
        octets++;
        if (i < s.len) {
            if (s.data[i] != '.') return false;
            i++;
        }
    }
    if (octets != 4) return false;
    out_ip = ip;
    return true;
}

bool cidr_contains_ipv4(StrView cidr, StrView ip_str) {
    uint32_t slash = cidr.len;
    for (uint32_t i = 0; i < cidr.len; ++i) {
        if (cidr.data[i] == '/') { slash = i; break; }
    }
    if (slash == cidr.len || slash + 1 >= cidr.len) return false;
    uint32_t net_ip = 0, target_ip = 0;
    if (!parse_ipv4(StrView(cidr.data, slash), net_ip)) return false;
    if (!parse_ipv4(ip_str, target_ip)) return false;
    uint32_t prefix = 0;
    for (uint32_t i = slash + 1; i < cidr.len; ++i) {
        if (cidr.data[i] < '0' || cidr.data[i] > '9') return false;
        prefix = prefix * 10 + static_cast<uint32_t>(cidr.data[i] - '0');
        if (prefix > 32) return false;
    }
    uint32_t mask = prefix == 0 ? 0u : (0xFFFFFFFFu << (32 - prefix));
    return (net_ip & mask) == (target_ip & mask);
}

bool glob_match_impl(const char *pat, uint32_t plen, const char *str, uint32_t slen, char delim) {
    uint32_t pi = 0, si = 0;
    uint32_t star_pi = UINT32_MAX, star_si = 0;
    bool star_double = false;
    while (si < slen) {
        if (pi + 1 < plen && pat[pi] == '*' && pat[pi + 1] == '*') {
            star_pi = pi;
            star_si = si;
            star_double = true;
            pi += 2;
        } else if (pi < plen && pat[pi] == '*') {
            star_pi = pi;
            star_si = si;
            star_double = false;
            pi++;
        } else if (pi < plen && (pat[pi] == '?' || pat[pi] == str[si])) {
            pi++;
            si++;
        } else if (star_pi != UINT32_MAX) {
            if (!star_double && delim != '\0' && str[star_si] == delim) return false;
            star_si++;
            si = star_si;
            pi = star_pi + (star_double ? 2 : 1);
        } else {
            return false;
        }
    }
    while (pi < plen && pat[pi] == '*') pi++;
    return pi == plen;
}

bool str_contains(StrView hay, StrView needle) {
    if (needle.len == 0) return true;
    if (needle.len > hay.len) return false;
    for (uint32_t i = 0; i + needle.len <= hay.len; ++i) {
        if (memcmp(hay.data + i, needle.data, needle.len) == 0) return true;
    }
    return false;
}

} // namespace

UnifierVM::UnifierVM(Arena &arena, const PolicyModule &mod, const Value *data_doc)
    : arena_(arena), mod_(mod), data_(data_doc) {
    for (uint32_t i = 0; i < mod_.rules.len; ++i) {
        StrView h = mod_.rules[i].head_name;
        bool exists = false;
        for (uint32_t j = 0; j < index_.size(); ++j) {
            if (index_[j].head_name.equals(h)) { exists = true; break; }
        }
        if (!exists) {
            RuleTrie *trie = arena_.alloc<RuleTrie>(1);
            *trie = RuleTrie(&arena_);
            trie->build(mod_, h);
            const Value *def = nullptr;
            for (uint32_t d = 0; d < mod_.defaults.len; ++d) {
                if (mod_.defaults[d].head_name.equals(h)) {
                    def = mod_.defaults[d].val;
                    break;
                }
            }
            index_.push(RuleIndexEntry{h, mod_.rules[i].kind, trie, def});
        }
    }
}

uint32_t UnifierVM::total_trie_nodes() const {
    uint32_t sum = 0;
    for (uint32_t i = 0; i < index_.size(); ++i) sum += index_[i].trie->node_count();
    return sum;
}

void UnifierVM::reset_for_input(const Value *input_doc) {
    input_ = input_doc;
    memo_.clear();
}

const RuleIndexEntry *UnifierVM::find_index(StrView head) const {
    for (uint32_t i = 0; i < index_.size(); ++i) {
        if (index_[i].head_name.equals(head)) return &index_[i];
    }
    return nullptr;
}

const Value *UnifierVM::eval_builtin(StrView name, Slice<const Value *> args) {
    stats_.builtin_calls++;
    if (name.equals_cstr("startswith") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::String) return nullptr;
        StrView s = args[0]->str_val, p = args[1]->str_val;
        bool ok = s.len >= p.len && (p.len == 0 || memcmp(s.data, p.data, p.len) == 0);
        return make_bool(arena_, ok);
    }
    if (name.equals_cstr("endswith") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::String) return nullptr;
        StrView s = args[0]->str_val, suf = args[1]->str_val;
        bool ok = s.len >= suf.len && (suf.len == 0 || memcmp(s.data + s.len - suf.len, suf.data, suf.len) == 0);
        return make_bool(arena_, ok);
    }
    if (name.equals_cstr("contains") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::String) return nullptr;
        return make_bool(arena_, str_contains(args[0]->str_val, args[1]->str_val));
    }
    if (name.equals_cstr("regex.match") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::String) return nullptr;
        int mlen = 0;
        int pos = re_match(args[0]->str_val.data, args[1]->str_val.data, &mlen);
        return make_bool(arena_, pos != -1);
    }
    if (name.equals_cstr("net.cidr_contains") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::String) return nullptr;
        return make_bool(arena_, cidr_contains_ipv4(args[0]->str_val, args[1]->str_val));
    }
    if (name.equals_cstr("glob.match") && args.len == 3) {
        if (args[0]->kind != ValKind::String || args[2]->kind != ValKind::String) return nullptr;
        char delim = '/';
        if (args[1]->kind == ValKind::Array && args[1]->elems.len > 0 &&
            args[1]->elems[0]->kind == ValKind::String && args[1]->elems[0]->str_val.len > 0) {
            delim = args[1]->elems[0]->str_val.data[0];
        }
        bool ok = glob_match_impl(args[0]->str_val.data, args[0]->str_val.len,
                                  args[2]->str_val.data, args[2]->str_val.len, delim);
        return make_bool(arena_, ok);
    }
    if (name.equals_cstr("count") && args.len == 1) {
        const Value *x = args[0];
        if (x->kind == ValKind::Array || x->kind == ValKind::Set)
            return make_number(arena_, static_cast<double>(x->elems.len));
        if (x->kind == ValKind::Object)
            return make_number(arena_, static_cast<double>(x->entries.len));
        if (x->kind == ValKind::String)
            return make_number(arena_, static_cast<double>(x->str_val.len));
        return nullptr;
    }
    if (name.equals_cstr("lower") && args.len == 1) {
        if (args[0]->kind != ValKind::String) return nullptr;
        StrView s = args[0]->str_val;
        char *buf = static_cast<char *>(glorp_malloc(s.len + 1));
        for (uint32_t i = 0; i < s.len; ++i) {
            char c = s.data[i];
            buf[i] = (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
        }
        buf[s.len] = '\0';
        return make_string(arena_, StrView(buf, s.len));
    }
    if (name.equals_cstr("sprintf") && args.len == 2) {
        if (args[0]->kind != ValKind::String || args[1]->kind != ValKind::Array) return nullptr;
        StrView fmt = args[0]->str_val;
        Slice<const Value *> vals = args[1]->elems;
        StrBuf out;
        uint32_t vi = 0;
        for (uint32_t i = 0; i < fmt.len; ++i) {
            if (fmt.data[i] == '%' && i + 1 < fmt.len && vi < vals.len) {
                char spec = fmt.data[++i];
                const Value *v = vals[vi++];
                if (spec == 's' && v->kind == ValKind::String) out.append(v->str_val);
                else if (spec == 'd' && v->kind == ValKind::Number) out.append_i64(static_cast<int64_t>(v->num_val));
                else if (v->kind == ValKind::String) out.append(v->str_val);
                else if (v->kind == ValKind::Number) out.append_i64(static_cast<int64_t>(v->num_val));
                else if (v->kind == ValKind::Bool) out.append(v->bool_val ? "true" : "false");
            } else {
                out.push(fmt.data[i]);
            }
        }
        return make_string(arena_, out.copy_into(arena_));
    }
    return nullptr;
}

const Value *UnifierVM::eval_ground_term(BindingFrame &frame, const Term *t) {
    if (!t) return nullptr;
    switch (t->kind) {
        case TermKind::Lit:
            return t->lit;
        case TermKind::Var:
            if (t->name.equals_cstr("input")) return input_;
            if (t->name.equals_cstr("data")) return data_;
            if (t->var_id < frame.num_vars && frame.slots[t->var_id]) return frame.slots[t->var_id];
            if (find_index(t->name)) return eval_virtual_doc(t->name);
            return nullptr;
        case TermKind::Ref: {
            const Value *cur = eval_ground_term(frame, t->ref_base);
            for (uint32_t i = 0; i < t->ref_path.len && cur; ++i) {
                const Value *seg = eval_ground_term(frame, t->ref_path[i]);
                if (!seg) return nullptr;
                if (cur->kind == ValKind::Object && seg->kind == ValKind::String) {
                    cur = cur->obj_get(seg->str_val);
                } else if (cur->kind == ValKind::Array && seg->kind == ValKind::Number) {
                    cur = cur->arr_get(static_cast<int64_t>(seg->num_val));
                } else if (cur->kind == ValKind::Set) {
                    cur = cur->set_contains(seg) ? seg : nullptr;
                } else {
                    return nullptr;
                }
            }
            return cur;
        }
        case TermKind::ArrayLit: {
            const Value **items = t->args.len ? arena_.alloc<const Value *>(t->args.len) : nullptr;
            for (uint32_t i = 0; i < t->args.len; ++i) {
                items[i] = eval_ground_term(frame, t->args[i]);
                if (!items[i]) return nullptr;
            }
            return make_array(arena_, Slice<const Value *>{items, t->args.len});
        }
        case TermKind::SetLit: {
            const Value **items = t->args.len ? arena_.alloc<const Value *>(t->args.len) : nullptr;
            for (uint32_t i = 0; i < t->args.len; ++i) {
                items[i] = eval_ground_term(frame, t->args[i]);
                if (!items[i]) return nullptr;
            }
            return make_set(arena_, items, t->args.len);
        }
        case TermKind::ObjectLit: {
            ObjEntry *ents = t->obj_pairs.len ? arena_.alloc<ObjEntry>(t->obj_pairs.len) : nullptr;
            for (uint32_t i = 0; i < t->obj_pairs.len; ++i) {
                const Value *kv = eval_ground_term(frame, t->obj_pairs[i].key);
                const Value *vv = eval_ground_term(frame, t->obj_pairs[i].val);
                if (!kv || kv->kind != ValKind::String || !vv) return nullptr;
                ents[i].key = kv->str_val;
                ents[i].val = vv;
            }
            return make_object(arena_, ents, t->obj_pairs.len);
        }
        case TermKind::Call: {
            const Value **args = t->args.len ? arena_.alloc<const Value *>(t->args.len) : nullptr;
            for (uint32_t i = 0; i < t->args.len; ++i) {
                args[i] = eval_ground_term(frame, t->args[i]);
                if (!args[i]) return nullptr;
            }
            return eval_builtin(t->name, Slice<const Value *>{args, t->args.len});
        }
    }
    return nullptr;
}

void UnifierVM::eval_ref_step(BindingFrame &frame, const Term *ref, uint32_t idx, const Value *cur, ValCb cb) {
    if (!cur) return;
    if (idx == ref->ref_path.len) {
        cb(cur);
        return;
    }
    const Term *seg = ref->ref_path[idx];
    if (seg->kind == TermKind::Var &&
        !seg->name.equals_cstr("input") && !seg->name.equals_cstr("data") &&
        !find_index(seg->name) &&
        seg->var_id < frame.num_vars && frame.slots[seg->var_id] == nullptr) {
        if (cur->kind == ValKind::Array) {
            for (uint32_t i = 0; i < cur->elems.len; ++i) {
                uint32_t mark = frame.mark();
                frame.bind(seg->var_id, make_number(arena_, static_cast<double>(i)));
                eval_ref_step(frame, ref, idx + 1, cur->elems[i], cb);
                frame.unwind(mark);
                stats_.backtracks++;
            }
        } else if (cur->kind == ValKind::Object) {
            for (uint32_t i = 0; i < cur->entries.len; ++i) {
                uint32_t mark = frame.mark();
                frame.bind(seg->var_id, make_string(arena_, cur->entries[i].key));
                eval_ref_step(frame, ref, idx + 1, cur->entries[i].val, cb);
                frame.unwind(mark);
                stats_.backtracks++;
            }
        } else if (cur->kind == ValKind::Set) {
            for (uint32_t i = 0; i < cur->elems.len; ++i) {
                uint32_t mark = frame.mark();
                frame.bind(seg->var_id, cur->elems[i]);
                eval_ref_step(frame, ref, idx + 1, cur->elems[i], cb);
                frame.unwind(mark);
                stats_.backtracks++;
            }
        }
        return;
    }

    const Value *k = eval_ground_term(frame, seg);
    if (!k) return;
    const Value *next = nullptr;
    if (cur->kind == ValKind::Object && k->kind == ValKind::String) {
        next = cur->obj_get(k->str_val);
    } else if (cur->kind == ValKind::Array && k->kind == ValKind::Number) {
        next = cur->arr_get(static_cast<int64_t>(k->num_val));
    } else if (cur->kind == ValKind::Set) {
        next = cur->set_contains(k) ? k : nullptr;
    }
    if (next) eval_ref_step(frame, ref, idx + 1, next, cb);
}

void UnifierVM::eval_term_all(BindingFrame &frame, const Term *t, ValCb cb) {
    if (!t) return;
    if (t->kind == TermKind::Ref) {
        const Value *base = eval_ground_term(frame, t->ref_base);
        if (base) eval_ref_step(frame, t, 0, base, cb);
        return;
    }
    if (t->kind == TermKind::Call) {
        if (t->args.len == 2) {
            auto f0 = [&](const Value *v0) {
                auto f1 = [&](const Value *v1) {
                    const Value *arr[2] = {v0, v1};
                    const Value *r = eval_builtin(t->name, Slice<const Value *>{arr, 2});
                    if (r) cb(r);
                };
                eval_term_all(frame, t->args[1], make_val_cb(f1));
            };
            eval_term_all(frame, t->args[0], make_val_cb(f0));
            return;
        }
        if (t->args.len == 1) {
            auto f0 = [&](const Value *v0) {
                const Value *arr[1] = {v0};
                const Value *r = eval_builtin(t->name, Slice<const Value *>{arr, 1});
                if (r) cb(r);
            };
            eval_term_all(frame, t->args[0], make_val_cb(f0));
            return;
        }
    }
    const Value *v = eval_ground_term(frame, t);
    if (v) cb(v);
}

void UnifierVM::unify_term_val(BindingFrame &frame, const Term *t, const Value *v, VoidCb cb) {
    stats_.unify_calls++;
    if (!t || !v) return;
    if (t->kind == TermKind::Var &&
        !t->name.equals_cstr("input") && !t->name.equals_cstr("data") &&
        !find_index(t->name)) {
        uint32_t mark = frame.mark();
        if (frame.bind(t->var_id, v)) {
            cb();
            frame.unwind(mark);
        }
        return;
    }
    if (t->kind == TermKind::ArrayLit) {
        if (v->kind != ValKind::Array || v->elems.len != t->args.len) return;
        uint32_t mark = frame.mark();
        bool ok = true;
        for (uint32_t i = 0; i < t->args.len; ++i) {
            const Term *et = t->args[i];
            if (et->kind == TermKind::Var && !find_index(et->name)) {
                if (!frame.bind(et->var_id, v->elems[i])) { ok = false; break; }
            } else {
                const Value *ev = eval_ground_term(frame, et);
                if (!ev || !value_equal(ev, v->elems[i])) { ok = false; break; }
            }
        }
        if (ok) cb();
        frame.unwind(mark);
        return;
    }
    if (t->kind == TermKind::ObjectLit) {
        if (v->kind != ValKind::Object) return;
        uint32_t mark = frame.mark();
        bool ok = true;
        for (uint32_t i = 0; i < t->obj_pairs.len; ++i) {
            const Value *kv = eval_ground_term(frame, t->obj_pairs[i].key);
            if (!kv || kv->kind != ValKind::String) { ok = false; break; }
            const Value *mv = v->obj_get(kv->str_val);
            if (!mv) { ok = false; break; }
            const Term *vt = t->obj_pairs[i].val;
            if (vt->kind == TermKind::Var && !find_index(vt->name)) {
                if (!frame.bind(vt->var_id, mv)) { ok = false; break; }
            } else {
                const Value *ev = eval_ground_term(frame, vt);
                if (!ev || !value_equal(ev, mv)) { ok = false; break; }
            }
        }
        if (ok) cb();
        frame.unwind(mark);
        return;
    }
    auto f = [&](const Value *tv) {
        if (value_equal(tv, v)) cb();
    };
    eval_term_all(frame, t, make_val_cb(f));
}

bool UnifierVM::eval_stmt_check(BindingFrame &frame, const Stmt *st) {
    Rule synthetic{};
    Stmt *arr[1] = {const_cast<Stmt *>(st)};
    synthetic.body = Slice<Stmt *>{arr, 1};
    bool found = false;
    auto on_sol = [&]() { found = true; };
    eval_body(frame, synthetic, 0, make_void_cb(on_sol));
    return found;
}

void UnifierVM::eval_body(BindingFrame &frame, const Rule &rule, uint32_t stmt_idx, VoidCb on_sol) {
    if (stmt_idx >= rule.body.len) {
        on_sol();
        return;
    }
    const Stmt *st = rule.body[stmt_idx];
    switch (st->kind) {
        case StmtKind::Term: {
            auto f = [&](const Value *v) {
                if (v && v->is_truthy()) {
                    eval_body(frame, rule, stmt_idx + 1, on_sol);
                }
            };
            eval_term_all(frame, st->lhs, make_val_cb(f));
            break;
        }
        case StmtKind::Not: {
            uint32_t mark = frame.mark();
            bool inner = eval_stmt_check(frame, st->negated);
            frame.unwind(mark);
            if (!inner) {
                eval_body(frame, rule, stmt_idx + 1, on_sol);
            }
            break;
        }
        case StmtKind::SomeIn: {
            auto f = [&](const Value *coll) {
                if (coll->kind == ValKind::Array) {
                    for (uint32_t i = 0; i < coll->elems.len; ++i) {
                        uint32_t mark = frame.mark();
                        bool ok = true;
                        if (st->some_key_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_key_var),
                                            make_number(arena_, static_cast<double>(i)));
                        if (ok && st->some_val_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_val_var), coll->elems[i]);
                        if (ok) eval_body(frame, rule, stmt_idx + 1, on_sol);
                        frame.unwind(mark);
                        stats_.backtracks++;
                    }
                } else if (coll->kind == ValKind::Set) {
                    for (uint32_t i = 0; i < coll->elems.len; ++i) {
                        uint32_t mark = frame.mark();
                        bool ok = true;
                        if (st->some_key_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_key_var), coll->elems[i]);
                        if (ok && st->some_val_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_val_var), coll->elems[i]);
                        if (ok) eval_body(frame, rule, stmt_idx + 1, on_sol);
                        frame.unwind(mark);
                        stats_.backtracks++;
                    }
                } else if (coll->kind == ValKind::Object) {
                    for (uint32_t i = 0; i < coll->entries.len; ++i) {
                        uint32_t mark = frame.mark();
                        bool ok = true;
                        if (st->some_key_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_key_var),
                                            make_string(arena_, coll->entries[i].key));
                        if (ok && st->some_val_var >= 0)
                            ok = frame.bind(static_cast<uint16_t>(st->some_val_var), coll->entries[i].val);
                        if (ok) eval_body(frame, rule, stmt_idx + 1, on_sol);
                        frame.unwind(mark);
                        stats_.backtracks++;
                    }
                }
            };
            eval_term_all(frame, st->rhs, make_val_cb(f));
            break;
        }
        case StmtKind::Assign:
        case StmtKind::Unify: {
            bool rhs_unbound_var = (st->rhs->kind == TermKind::Var &&
                                    !st->rhs->name.equals_cstr("input") &&
                                    !st->rhs->name.equals_cstr("data") &&
                                    !find_index(st->rhs->name) &&
                                    st->rhs->var_id < frame.num_vars &&
                                    frame.slots[st->rhs->var_id] == nullptr);
            auto next_step = [&]() {
                eval_body(frame, rule, stmt_idx + 1, on_sol);
            };
            if (rhs_unbound_var) {
                auto f = [&](const Value *lv) {
                    unify_term_val(frame, st->rhs, lv, make_void_cb(next_step));
                };
                eval_term_all(frame, st->lhs, make_val_cb(f));
            } else {
                auto f = [&](const Value *rv) {
                    unify_term_val(frame, st->lhs, rv, make_void_cb(next_step));
                };
                eval_term_all(frame, st->rhs, make_val_cb(f));
            }
            break;
        }
        case StmtKind::Compare: {
            auto fl = [&](const Value *lv) {
                auto fr = [&](const Value *rv) {
                    bool pass = false;
                    switch (st->cmp_op) {
                        case CmpOp::Eq: pass = value_equal(lv, rv); break;
                        case CmpOp::Ne: pass = !value_equal(lv, rv); break;
                        case CmpOp::Lt: pass = value_compare(lv, rv) < 0; break;
                        case CmpOp::Le: pass = value_compare(lv, rv) <= 0; break;
                        case CmpOp::Gt: pass = value_compare(lv, rv) > 0; break;
                        case CmpOp::Ge: pass = value_compare(lv, rv) >= 0; break;
                        case CmpOp::In:
                            if (rv->kind == ValKind::Array) {
                                for (uint32_t i = 0; i < rv->elems.len; ++i) {
                                    if (value_equal(lv, rv->elems[i])) { pass = true; break; }
                                }
                            } else if (rv->kind == ValKind::Set) {
                                pass = rv->set_contains(lv);
                            } else if (rv->kind == ValKind::Object && lv->kind == ValKind::String) {
                                pass = rv->obj_get(lv->str_val) != nullptr;
                            }
                            break;
                    }
                    if (pass) {
                        eval_body(frame, rule, stmt_idx + 1, on_sol);
                    }
                };
                eval_term_all(frame, st->rhs, make_val_cb(fr));
            };
            eval_term_all(frame, st->lhs, make_val_cb(fl));
            break;
        }
    }
}

const Value *UnifierVM::eval_virtual_doc(StrView head_name) {
    for (uint32_t i = 0; i < memo_.size(); ++i) {
        if (memo_[i].head_name.equals(head_name)) {
            stats_.cache_hits++;
            return memo_[i].defined ? memo_[i].val : nullptr;
        }
    }

    const RuleIndexEntry *entry = find_index(head_name);
    if (!entry) return nullptr;

    Vec<uint32_t> candidates;
    entry->trie->lookup(input_, candidates, stats_.trie);

    const Value *result = nullptr;
    if (entry->kind == RuleKind::Complete) {
        for (uint32_t i = 0; i < candidates.size() && !result; ++i) {
            const Rule &r = mod_.rules[candidates[i]];
            BindingFrame frame{};
            frame.num_vars = r.num_vars;
            if (r.num_vars > 0) frame.slots = arena_.alloc<const Value *>(r.num_vars);
            stats_.frame_pushes++;
            auto sol = [&]() {
                if (!result) {
                    const Value *v = eval_ground_term(frame, r.val_term);
                    if (v) result = v;
                }
            };
            eval_body(frame, r, 0, make_void_cb(sol));
        }
        if (!result && entry->default_val) result = entry->default_val;
    } else if (entry->kind == RuleKind::PartialSet) {
        Vec<const Value *> elems;
        for (uint32_t i = 0; i < candidates.size(); ++i) {
            const Rule &r = mod_.rules[candidates[i]];
            BindingFrame frame{};
            frame.num_vars = r.num_vars;
            if (r.num_vars > 0) frame.slots = arena_.alloc<const Value *>(r.num_vars);
            stats_.frame_pushes++;
            auto sol = [&]() {
                const Value *k = eval_ground_term(frame, r.key_term);
                if (k) elems.push(k);
            };
            eval_body(frame, r, 0, make_void_cb(sol));
        }
        result = make_set(arena_, elems.data_, elems.size());
    } else if (entry->kind == RuleKind::PartialObject) {
        Vec<ObjEntry> pairs;
        for (uint32_t i = 0; i < candidates.size(); ++i) {
            const Rule &r = mod_.rules[candidates[i]];
            BindingFrame frame{};
            frame.num_vars = r.num_vars;
            if (r.num_vars > 0) frame.slots = arena_.alloc<const Value *>(r.num_vars);
            stats_.frame_pushes++;
            auto sol = [&]() {
                const Value *k = eval_ground_term(frame, r.key_term);
                const Value *v = eval_ground_term(frame, r.val_term);
                if (k && k->kind == ValKind::String && v) {
                    pairs.push(ObjEntry{k->str_val, v});
                }
            };
            eval_body(frame, r, 0, make_void_cb(sol));
        }
        result = make_object(arena_, pairs.data_, pairs.size());
    }

    memo_.push(MemoEntry{head_name, result, result != nullptr});
    return result;
}

} // namespace rego
