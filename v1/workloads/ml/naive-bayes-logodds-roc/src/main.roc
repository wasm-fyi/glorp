app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# 8 classes x 32 vocab features -> 256 log-likelihood entries (scaled negative ints)
build_loglik : U64, List(I32) -> List(I32)
build_loglik = |i, acc|
    if i >= 256 {
        acc
    } else {
        cls = (i // 32).to_i32_wrap()
        feat = (i % 32).to_i32_wrap()
        affinity = if (feat % 8) == cls { 12 } else { 55 + ((cls * 17 + feat * 29) % 140) }
        build_loglik(i + 1, List.append(acc, 0 - affinity))
    }

score_doc_class : List(I32), U64, U64, U64, I32 -> I32
score_doc_class = |ll, doc, cls, f, score|
    if f >= 32 {
        score
    } else {
        tf = ((doc * 19 + f * 37 + (doc // 4) * 7) % 11)
        cnt = if tf < 7 { 0 } else { (tf - 6).to_i32_wrap() }
        w = get_i32(ll, cls * 32 + f)
        score_doc_class(ll, doc, cls, f + 1, score + cnt * w)
    }

best_class : List(I32), U64, U64, U64, I32 -> (U64, I32)
best_class = |ll, doc, cls, best_c, best_s|
    if cls >= 8 {
        (best_c, best_s)
    } else {
        prior = 0 - ((cls.to_i32_wrap() * 13 + 20) % 60)
        s = score_doc_class(ll, doc, cls, 0, prior)
        if s > best_s {
            best_class(ll, doc, cls + 1, cls, s)
        } else {
            best_class(ll, doc, cls + 1, best_c, best_s)
        }
    }

eval_docs : List(I32), U64, I32 -> I32
eval_docs = |ll, doc, acc|
    if doc >= 96 {
        acc
    } else {
        (bc, bs) = best_class(ll, doc, 0, 0, -2147483647)
        eval_docs(ll, doc + 1, mod_p(acc * 31 + bc.to_i32_wrap() * 101 + (0 - bs)))
    }

main! : () => I32
main! = || {
    ll = build_loglik(0, [])
    eval_docs(ll, 0, 0)
}
