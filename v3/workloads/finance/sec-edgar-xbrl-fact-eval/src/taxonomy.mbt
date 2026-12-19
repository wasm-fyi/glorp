// ============================================================================
// US-GAAP Taxonomy Calculation Linkbase DAG & Topological Sort
// ============================================================================

priv struct Taxonomy {
  concepts : @hashmap.HashMap[String, TaxonomyConcept]
  children_of : @hashmap.HashMap[String, Array[CalcArc]]
  topo_order : Array[String]
}

fn build_us_gaap_taxonomy(inject_cycle : Bool) -> Taxonomy raise XbrlError {
  let concept_defs : Array[TaxonomyConcept] = [
    // Balance Sheet - Assets (Instant, Debit, USD)
    { name: "Assets", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "AssetsCurrent", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "CashAndCashEquivalentsAtCarryingValue", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "ShortTermInvestments", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "AccountsReceivableNetCurrent", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "InventoryNet", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "PrepaidExpenseAndOtherAssetsCurrent", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "AssetsNoncurrent", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "PropertyPlantAndEquipmentNet", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "Goodwill", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "IntangibleAssetsNetExcludingGoodwill", is_instant: true, balance: Debit, expected_unit: USD },
    { name: "OtherAssetsNoncurrent", is_instant: true, balance: Debit, expected_unit: USD },
    // Balance Sheet - Liabilities & Equity (Instant, Credit, USD)
    { name: "LiabilitiesAndStockholdersEquity", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "Liabilities", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "LiabilitiesCurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "AccountsPayableCurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "AccruedLiabilitiesCurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "ShortTermBorrowings", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "LiabilitiesNoncurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "LongTermDebtNoncurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "DeferredTaxLiabilitiesNoncurrent", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "StockholdersEquity", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "CommonStockIncludingAdditionalPaidInCapital", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "RetainedEarningsAccumulatedDeficit", is_instant: true, balance: Credit, expected_unit: USD },
    { name: "TreasuryStockValue", is_instant: true, balance: Debit, expected_unit: USD },
    // Income Statement (Duration)
    { name: "Revenues", is_instant: false, balance: Credit, expected_unit: USD },
    { name: "CostOfGoodsAndServicesSold", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "GrossProfit", is_instant: false, balance: Credit, expected_unit: USD },
    { name: "OperatingExpenses", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "ResearchAndDevelopmentExpense", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "SellingGeneralAndAdministrativeExpense", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "OperatingIncomeLoss", is_instant: false, balance: Credit, expected_unit: USD },
    { name: "InterestExpense", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "IncomeBeforeIncomeTaxes", is_instant: false, balance: Credit, expected_unit: USD },
    { name: "IncomeTaxExpenseBenefit", is_instant: false, balance: Debit, expected_unit: USD },
    { name: "NetIncomeLoss", is_instant: false, balance: Credit, expected_unit: USD },
    { name: "WeightedAverageNumberOfDilutedSharesOutstanding", is_instant: false, balance: Debit, expected_unit: Shares },
    { name: "EarningsPerShareDiluted", is_instant: false, balance: Credit, expected_unit: UsdPerShare },
  ]

  let concepts : @hashmap.HashMap[String, TaxonomyConcept] = @hashmap.HashMap::new()
  let children_of : @hashmap.HashMap[String, Array[CalcArc]] = @hashmap.HashMap::new()
  let in_degree : @hashmap.HashMap[String, Int] = @hashmap.HashMap::new()
  let parents_of : @hashmap.HashMap[String, Array[String]] = @hashmap.HashMap::new()

  for i = 0; i < concept_defs.length(); i = i + 1 {
    let c = concept_defs[i]
    concepts.set(c.name, c)
    children_of.set(c.name, [])
    in_degree.set(c.name, 0)
    parents_of.set(c.name, [])
  }

  let arcs : Array[CalcArc] = [
    // Assets roll-up
    { parent: "AssetsCurrent", child: "CashAndCashEquivalentsAtCarryingValue", weight: 1.0 },
    { parent: "AssetsCurrent", child: "ShortTermInvestments", weight: 1.0 },
    { parent: "AssetsCurrent", child: "AccountsReceivableNetCurrent", weight: 1.0 },
    { parent: "AssetsCurrent", child: "InventoryNet", weight: 1.0 },
    { parent: "AssetsCurrent", child: "PrepaidExpenseAndOtherAssetsCurrent", weight: 1.0 },
    { parent: "AssetsNoncurrent", child: "PropertyPlantAndEquipmentNet", weight: 1.0 },
    { parent: "AssetsNoncurrent", child: "Goodwill", weight: 1.0 },
    { parent: "AssetsNoncurrent", child: "IntangibleAssetsNetExcludingGoodwill", weight: 1.0 },
    { parent: "AssetsNoncurrent", child: "OtherAssetsNoncurrent", weight: 1.0 },
    { parent: "Assets", child: "AssetsCurrent", weight: 1.0 },
    { parent: "Assets", child: "AssetsNoncurrent", weight: 1.0 },
    // Liabilities & Equity roll-up
    { parent: "LiabilitiesCurrent", child: "AccountsPayableCurrent", weight: 1.0 },
    { parent: "LiabilitiesCurrent", child: "AccruedLiabilitiesCurrent", weight: 1.0 },
    { parent: "LiabilitiesCurrent", child: "ShortTermBorrowings", weight: 1.0 },
    { parent: "LiabilitiesNoncurrent", child: "LongTermDebtNoncurrent", weight: 1.0 },
    { parent: "LiabilitiesNoncurrent", child: "DeferredTaxLiabilitiesNoncurrent", weight: 1.0 },
    { parent: "Liabilities", child: "LiabilitiesCurrent", weight: 1.0 },
    { parent: "Liabilities", child: "LiabilitiesNoncurrent", weight: 1.0 },
    { parent: "StockholdersEquity", child: "CommonStockIncludingAdditionalPaidInCapital", weight: 1.0 },
    { parent: "StockholdersEquity", child: "RetainedEarningsAccumulatedDeficit", weight: 1.0 },
    { parent: "StockholdersEquity", child: "TreasuryStockValue", weight: -1.0 },
    { parent: "LiabilitiesAndStockholdersEquity", child: "Liabilities", weight: 1.0 },
    { parent: "LiabilitiesAndStockholdersEquity", child: "StockholdersEquity", weight: 1.0 },
    // Income Statement roll-up
    { parent: "GrossProfit", child: "Revenues", weight: 1.0 },
    { parent: "GrossProfit", child: "CostOfGoodsAndServicesSold", weight: -1.0 },
    { parent: "OperatingExpenses", child: "ResearchAndDevelopmentExpense", weight: 1.0 },
    { parent: "OperatingExpenses", child: "SellingGeneralAndAdministrativeExpense", weight: 1.0 },
    { parent: "OperatingIncomeLoss", child: "GrossProfit", weight: 1.0 },
    { parent: "OperatingIncomeLoss", child: "OperatingExpenses", weight: -1.0 },
    { parent: "IncomeBeforeIncomeTaxes", child: "OperatingIncomeLoss", weight: 1.0 },
    { parent: "IncomeBeforeIncomeTaxes", child: "InterestExpense", weight: -1.0 },
    { parent: "NetIncomeLoss", child: "IncomeBeforeIncomeTaxes", weight: 1.0 },
    { parent: "NetIncomeLoss", child: "IncomeTaxExpenseBenefit", weight: -1.0 },
  ]

  if inject_cycle {
    arcs.push({ parent: "AssetsCurrent", child: "Assets", weight: 1.0 })
  }

  // Bottom-up topological order: edge child -> parent
  for i = 0; i < arcs.length(); i = i + 1 {
    let a = arcs[i]
    match children_of.get(a.parent) {
      Some(arr) => arr.push(a)
      None => ()
    }
    match parents_of.get(a.child) {
      Some(parr) => parr.push(a.parent)
      None => ()
    }
    let deg = in_degree.get(a.parent).unwrap_or(0)
    in_degree.set(a.parent, deg + 1)
  }

  let q : @deque.Deque[String] = @deque.Deque::new()
  for i = 0; i < concept_defs.length(); i = i + 1 {
    let name = concept_defs[i].name
    if in_degree.get(name).unwrap_or(0) == 0 {
      q.push_back(name)
    }
  }

  let topo_order : Array[String] = []
  while true {
    match q.pop_front() {
      Some(u) => {
        topo_order.push(u)
        match parents_of.get(u) {
          Some(ps) =>
            for j = 0; j < ps.length(); j = j + 1 {
              let p = ps[j]
              let nd = in_degree.get(p).unwrap_or(0) - 1
              in_degree.set(p, nd)
              if nd == 0 {
                q.push_back(p)
              }
            }
          None => ()
        }
      }
      None => break
    }
  }

  if topo_order.length() != concept_defs.length() {
    raise CyclicLinkbase("US-GAAP calculation linkbase contains a directed cycle")
  }

  { concepts, children_of, topo_order }
}
