// Benchmark Entrypoint: GraphQL AST Normalizer, APQ Matcher, & Federation Planner

fn get_query_pairs() -> Array[(String, String, Bool)] {
  // (query_a, query_b_equivalent, expect_apq_registered)
  [
    (
      "query GetProduct($sku: ID!) { product(sku: $sku, locale: \"en-US\") { title priceCents weightGrams reviews(limit: 5) { rating body } shippingEstimate { days cost } } }",
      "# Reordered fields/args & alias + fragment spread\nquery ProductAlias($sku: ID!) { p: product(locale: \"en-US\", sku: $sku) { ...ProdCore shippingEstimate { cost days } reviews(limit: 5) { body rating } } }\nfragment ProdCore on Product { weightGrams title priceCents }",
      true,
    ),
    (
      "query UserDashboard($id: ID!) { viewer { id name email loyaltyTier recentOrders(first: 3) { id totalCents } reviewCount } }",
      "query Dash($id: ID!) { me: viewer { reviewCount ...UserInfo recentOrders(first: 3) { totalCents id } } }\nfragment UserInfo on User { email name id loyaltyTier }",
      true,
    ),
    (
      "query OrderFulfillment($oid: ID!) { order(id: $oid) { id status buyer { name tier } fulfillmentStatus items { sku qty product { title inStock } } } }",
      "query OrderDetail($oid: ID!) { o: order(id: $oid) { fulfillmentStatus items { qty sku product { inStock title } } status buyer { tier name } id } }",
      true,
    ),
    (
      "query TopCatalog($filter: FilterInput) { topProducts(filter: {category: \"edge\", inStock: true}, limit: 10) { sku title ratingSummary { avg count } } }",
      "query Catalog($filter: FilterInput) { topProducts(limit: 10, filter: {inStock: true, category: \"edge\"}) { ratingSummary { count avg } ... on Product { sku title } } }",
      false,
    ),
    (
      "query CombinedGateway($uid: ID!, $sku: ID!) { user(id: $uid) { id name reviewCount } product(sku: $sku) { sku title shippingEstimate { days } reviews { rating } } }",
      "query Combined($uid: ID!, $sku: ID!) { p: product(sku: $sku) { reviews { rating } shippingEstimate { days } title sku } u: user(id: $uid) { reviewCount name id } }",
      true,
    ),
  ]
}

pub fn benchmark() -> UInt64 {
  let schema = build_edge_supergraph()
  let pairs = get_query_pairs()
  let apq_manifest : @hashmap.HashMap[UInt64, String] = @hashmap.HashMap([])
  let buf = @buffer.Buffer(capacity=256)
  let mut h : UInt64 = 0xcbf29ce484222325UL
  let mut apq_hits = 0
  let mut total_steps = 0

  // Phase 1: Parse, normalize, and register APQ canonical hashes for pairs[i].0
  for i = 0; i < pairs.length(); i = i + 1 {
    let (qa, _qb, registered) = pairs[i]
    let doc = try parse_graphql(qa) catch {
      _ => abort("GraphQL parse error on qa")
    }
    let norm = normalize_document(schema, doc, strip_aliases=true)
    let canon = format_canonical_op(norm)
    let digest = apq_hash(canon)
    if registered {
      apq_manifest[digest] = canon
    }
    h = hash_str(h, canon)
    h = mix64(h, digest)
  }

  // Phase 2: Parse reordered/aliased/fragment-spread variants qb, verify identical APQ hash, and plan federation
  for round = 0; round < 4; round = round + 1 {
    for i = 0; i < pairs.length(); i = i + 1 {
      let (qa, qb, _reg) = pairs[i]
      let doc_a = try parse_graphql(qa) catch { _ => abort("parse qa failed") }
      let doc_b = try parse_graphql(qb) catch { _ => abort("parse qb failed") }
      let norm_a = normalize_document(schema, doc_a, strip_aliases=true)
      let norm_b = normalize_document(schema, doc_b, strip_aliases=true)
      let canon_a = format_canonical_op(norm_a)
      let canon_b = format_canonical_op(norm_b)
      if canon_a != canon_b {
        abort("canonical GraphQL AST mismatch between equivalent queries")
      }
      let digest = apq_hash(canon_b)
      match apq_manifest.get(digest) {
        Some(stored) => {
          apq_hits = apq_hits + 1
          h = hash_str(h, stored)
        }
        None => h = mix64(h, 0xDEAD0001UL)
      }

      // Plan subgraph federation on alias-preserving expanded AST
      let exec_op = normalize_document(schema, doc_b, strip_aliases=false)
      let plan = plan_federated_query(schema, exec_op)
      total_steps = total_steps + plan.length()
      h = hash_fetch_plan(h, plan)
      if round == 0 {
        buf.write_uint_le(plan.length().reinterpret_as_uint())
      }
    }
  }

  if apq_hits != 16 || total_steps < 40 {
    abort("unexpected GraphQL APQ hits or federation step count")
  }

  let summary = buf.to_bytes()
  for i = 0; i < summary.length(); i = i + 1 {
    h = mix64(h, summary[i].to_uint64())
  }
  mix64(h, total_steps.to_uint64())
}
