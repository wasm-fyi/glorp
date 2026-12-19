// ============================================================================
// Embedded Realistic SEC EDGAR XBRL-JSON Filings (10-K / 10-Q + Fault Cases)
// ============================================================================

fn build_filing_json(
  cik : String,
  cash : Double,
  st_inv : Double,
  ar : Double,
  inv : Double,
  prepaid : Double,
  ppe : Double,
  goodwill : Double,
  intang : Double,
  other_nc : Double,
  ap : Double,
  accrued : Double,
  st_debt : Double,
  lt_debt : Double,
  dtl : Double,
  paid_in : Double,
  ret_earn : Double,
  treasury : Double,
  rev_americas : Double,
  rev_europe : Double,
  rev_apac : Double,
  cogs : Double,
  rd : Double,
  sga : Double,
  interest : Double,
  tax : Double,
  shares : Double,
  inject_bs_error : Double,
  inject_bad_ctx_unit : Bool
) -> String {
  let ca = cash + st_inv + ar + inv + prepaid
  let nca = ppe + goodwill + intang + other_nc
  let assets = ca + nca + inject_bs_error
  let cl = ap + accrued + st_debt
  let ncl = lt_debt + dtl
  let liab = cl + ncl
  let eq = paid_in + ret_earn - treasury
  let lse = liab + eq
  let rev = rev_americas + rev_europe + rev_apac
  let gp = rev - cogs
  let opex = rd + sga
  let opinc = gp - opex
  let ebt = opinc - interest
  let ni = ebt - tax
  let eps = ni / shares

  let cash_ctx = if inject_bad_ctx_unit { "C_DUR" } else { "C_INST" }
  let rev_unit = if inject_bad_ctx_unit { "shares" } else { "USD" }

  "{" +
  "\"cik\":\"" + cik + "\"," +
  "\"contexts\":[" +
  "{\"id\":\"C_INST\",\"periodType\":\"instant\",\"instant\":\"2025-12-31\",\"dims\":[]}," +
  "{\"id\":\"C_DUR\",\"periodType\":\"duration\",\"start\":\"2025-01-01\",\"end\":\"2025-12-31\",\"dims\":[]}," +
  "{\"id\":\"C_SEG_AMER\",\"periodType\":\"duration\",\"start\":\"2025-01-01\",\"end\":\"2025-12-31\",\"dims\":[{\"axis\":\"StatementBusinessSegmentsAxis\",\"member\":\"AmericasMember\"}]}," +
  "{\"id\":\"C_SEG_EUR\",\"periodType\":\"duration\",\"start\":\"2025-01-01\",\"end\":\"2025-12-31\",\"dims\":[{\"axis\":\"StatementBusinessSegmentsAxis\",\"member\":\"EuropeMember\"}]}," +
  "{\"id\":\"C_SEG_APAC\",\"periodType\":\"duration\",\"start\":\"2025-01-01\",\"end\":\"2025-12-31\",\"dims\":[{\"axis\":\"StatementBusinessSegmentsAxis\",\"member\":\"AsiaPacificMember\"}]}" +
  "]," +
  "\"facts\":[" +
  "{\"concept\":\"CashAndCashEquivalentsAtCarryingValue\",\"contextRef\":\"" + cash_ctx + "\",\"unit\":\"USD\",\"value\":" + cash.to_string() + "}," +
  "{\"concept\":\"ShortTermInvestments\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + st_inv.to_string() + "}," +
  "{\"concept\":\"AccountsReceivableNetCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ar.to_string() + "}," +
  "{\"concept\":\"InventoryNet\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + inv.to_string() + "}," +
  "{\"concept\":\"PrepaidExpenseAndOtherAssetsCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + prepaid.to_string() + "}," +
  "{\"concept\":\"AssetsCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ca.to_string() + "}," +
  "{\"concept\":\"PropertyPlantAndEquipmentNet\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ppe.to_string() + "}," +
  "{\"concept\":\"Goodwill\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + goodwill.to_string() + "}," +
  "{\"concept\":\"IntangibleAssetsNetExcludingGoodwill\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + intang.to_string() + "}," +
  "{\"concept\":\"OtherAssetsNoncurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + other_nc.to_string() + "}," +
  "{\"concept\":\"AssetsNoncurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + nca.to_string() + "}," +
  "{\"concept\":\"Assets\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + assets.to_string() + "}," +
  "{\"concept\":\"AccountsPayableCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ap.to_string() + "}," +
  "{\"concept\":\"AccruedLiabilitiesCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + accrued.to_string() + "}," +
  "{\"concept\":\"ShortTermBorrowings\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + st_debt.to_string() + "}," +
  "{\"concept\":\"LiabilitiesCurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + cl.to_string() + "}," +
  "{\"concept\":\"LongTermDebtNoncurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + lt_debt.to_string() + "}," +
  "{\"concept\":\"DeferredTaxLiabilitiesNoncurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + dtl.to_string() + "}," +
  "{\"concept\":\"LiabilitiesNoncurrent\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ncl.to_string() + "}," +
  "{\"concept\":\"Liabilities\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + liab.to_string() + "}," +
  "{\"concept\":\"CommonStockIncludingAdditionalPaidInCapital\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + paid_in.to_string() + "}," +
  "{\"concept\":\"RetainedEarningsAccumulatedDeficit\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + ret_earn.to_string() + "}," +
  "{\"concept\":\"TreasuryStockValue\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + treasury.to_string() + "}," +
  "{\"concept\":\"StockholdersEquity\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + eq.to_string() + "}," +
  "{\"concept\":\"LiabilitiesAndStockholdersEquity\",\"contextRef\":\"C_INST\",\"unit\":\"USD\",\"value\":" + lse.to_string() + "}," +
  "{\"concept\":\"Revenues\",\"contextRef\":\"C_DUR\",\"unit\":\"" + rev_unit + "\",\"value\":" + rev.to_string() + "}," +
  "{\"concept\":\"Revenues\",\"contextRef\":\"C_SEG_AMER\",\"unit\":\"USD\",\"value\":" + rev_americas.to_string() + "}," +
  "{\"concept\":\"Revenues\",\"contextRef\":\"C_SEG_EUR\",\"unit\":\"USD\",\"value\":" + rev_europe.to_string() + "}," +
  "{\"concept\":\"Revenues\",\"contextRef\":\"C_SEG_APAC\",\"unit\":\"USD\",\"value\":" + rev_apac.to_string() + "}," +
  "{\"concept\":\"CostOfGoodsAndServicesSold\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + cogs.to_string() + "}," +
  "{\"concept\":\"GrossProfit\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + gp.to_string() + "}," +
  "{\"concept\":\"ResearchAndDevelopmentExpense\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + rd.to_string() + "}," +
  "{\"concept\":\"SellingGeneralAndAdministrativeExpense\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + sga.to_string() + "}," +
  "{\"concept\":\"OperatingExpenses\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + opex.to_string() + "}," +
  "{\"concept\":\"OperatingIncomeLoss\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + opinc.to_string() + "}," +
  "{\"concept\":\"InterestExpense\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + interest.to_string() + "}," +
  "{\"concept\":\"IncomeBeforeIncomeTaxes\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + ebt.to_string() + "}," +
  "{\"concept\":\"IncomeTaxExpenseBenefit\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + tax.to_string() + "}," +
  "{\"concept\":\"NetIncomeLoss\",\"contextRef\":\"C_DUR\",\"unit\":\"USD\",\"value\":" + ni.to_string() + "}," +
  "{\"concept\":\"WeightedAverageNumberOfDilutedSharesOutstanding\",\"contextRef\":\"C_DUR\",\"unit\":\"shares\",\"value\":" + shares.to_string() + "}," +
  "{\"concept\":\"EarningsPerShareDiluted\",\"contextRef\":\"C_DUR\",\"unit\":\"USD/shares\",\"value\":" + eps.to_string() + "}" +
  "]}"
}

fn get_edgar_filings() -> Array[String] {
  [
    // 1. Tech Hardware Corp (valid balanced 10-K: Assets = Liab + Equity = 244,980)
    build_filing_json(
      "0000320193",
      29965.0, 35228.0, 33410.0, 7286.0, 14695.0,
      45680.0, 18500.0, 4200.0, 56016.0,
      48960.0, 38842.0, 10912.0,
      55750.0, 6280.0,
      83276.0, 10540.0, 9580.0,
      167045.0, 101328.0, 122662.0,
      210352.0, 31370.0, 26097.0,
      3876.0, 29749.0, 15408.0,
      0.0, false,
    ),
    // 2. Cloud Enterprise Corp (valid 10-K)
    build_filing_json(
      "0000789019",
      18315.0, 57228.0, 56924.0, 1246.0, 26021.0,
      135591.0, 119220.0, 27597.0, 70021.0,
      21996.0, 62292.0, 2249.0,
      42688.0, 31040.0,
      100923.0, 266975.0, 16000.0,
      125300.0, 68400.0, 51422.0,
      74114.0, 29510.0, 32065.0,
      2935.0, 19651.0, 7469.0,
      0.0, false,
    ),
    // 3. Industrial Manufacturing Corp (valid 10-K)
    build_filing_json(
      "0000051143",
      14200.0, 6800.0, 21450.0, 34200.0, 5350.0,
      58900.0, 31200.0, 8400.0, 19500.0,
      18750.0, 14250.0, 6400.0,
      62500.0, 11800.0,
      41200.0, 59600.0, 14500.0,
      72400.0, 41800.0, 28600.0,
      98400.0, 4200.0, 18900.0,
      3100.0, 4250.0, 1820.0,
      0.0, false,
    ),
    // 4. Restated Audit Failure: Assets overstated by $5,500M
    build_filing_json(
      "0000019617",
      12000.0, 4500.0, 9800.0, 11200.0, 2500.0,
      28000.0, 9000.0, 3000.0, 5000.0,
      8200.0, 6800.0, 3000.0,
      29000.0, 4500.0,
      16500.0, 21000.0, 4000.0,
      44000.0, 22000.0, 14000.0,
      51000.0, 2800.0, 11200.0,
      1900.0, 3100.0, 1100.0,
      5500.0, false,
    ),
    // 5. Invalid Context/Unit Filing: Duration on Instant Cash & Shares on Revenues
    build_filing_json(
      "0000099999",
      8500.0, 2100.0, 6400.0, 5100.0, 1400.0,
      18000.0, 4500.0, 1200.0, 2800.0,
      4900.0, 3600.0, 1500.0,
      16000.0, 2400.0,
      11200.0, 12400.0, 2000.0,
      28000.0, 14000.0, 8000.0,
      31000.0, 1800.0, 7200.0,
      950.0, 2100.0, 850.0,
      0.0, true,
    ),
  ]
}
