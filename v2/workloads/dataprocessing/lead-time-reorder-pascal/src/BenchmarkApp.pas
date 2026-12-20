library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_stock: array[0..31] of LongInt;
  v_pipeline: array[0..383] of LongInt;
  v_estimate: array[0..31] of LongInt;
  v_pending: array[0..31] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_scenario: LongInt;
  v_i: LongInt;
  v_part: LongInt;
  v_day: LongInt;
  v_open: LongInt;
  v_arriving: LongInt;
  generated_0: LongInt;
  v_rush: LongInt;
  v_demand: LongInt;
  generated_1: LongInt;
  v_provided: LongInt;
  v_lead: LongInt;
  v_safety: LongInt;
  v_target: LongInt;
  v_position: LongInt;
  v_packs: LongInt;
  v_units: LongInt;
  v_slot: LongInt;
begin
  FillChar(v_stock, SizeOf(v_stock), 0);
  FillChar(v_pipeline, SizeOf(v_pipeline), 0);
  FillChar(v_estimate, SizeOf(v_estimate), 0);
  FillChar(v_pending, SizeOf(v_pending), 0);
  v_digest := 17;
  for v_scenario := 0 to (53 - 1) do begin
    for v_i := 0 to (384 - 1) do begin
      v_pipeline[v_i] := 0;
    end;
    for v_part := 0 to (32 - 1) do begin
      v_stock[v_part] := (51 + (((v_part * 7) + (v_scenario * 31)) mod 63));
      v_estimate[v_part] := 96;
      v_pending[v_part] := 0;
    end;
    for v_day := 0 to (138 - 1) do begin
      for v_part := 0 to (32 - 1) do begin
        v_open := ((v_part * 12) + (v_day mod 12));
        v_arriving := v_pipeline[v_open];
        v_stock[v_part] := (v_stock[v_part] + v_arriving);
        v_pending[v_part] := (v_pending[v_part] - v_arriving);
        v_pipeline[v_open] := 0;
        if ((((v_day + (v_part * 3)) + v_scenario) mod 37) < 4) then begin
          generated_0 := 15;
        end else begin
          generated_0 := 0;
        end;
        v_rush := generated_0;
        v_demand := ((((((v_day * 11) + (v_part * 19)) + (v_scenario * 7)) + ((v_day div 13) * 17)) mod 21) + v_rush);
        if (v_stock[v_part] < v_demand) then begin
          generated_1 := v_stock[v_part];
        end else begin
          generated_1 := v_demand;
        end;
        v_provided := generated_1;
        v_stock[v_part] := (v_stock[v_part] - v_provided);
        v_estimate[v_part] := (((7 * v_estimate[v_part]) + (v_demand * 8)) div 8);
        v_lead := (2 + ((((v_day div 13) + (v_part * 3)) + v_scenario) mod 9));
        v_safety := (10 + (v_part mod 11));
        v_target := (((v_estimate[v_part] * (v_lead + 2)) div 8) + v_safety);
        v_position := (v_stock[v_part] + v_pending[v_part]);
        if (v_position < v_target) then begin
          v_packs := (((v_target - v_position) + 7) div 8);
          v_units := (v_packs * 8);
          v_slot := ((v_part * 12) + ((v_day + v_lead) mod 12));
          v_pipeline[v_slot] := (v_pipeline[v_slot] + v_units);
          v_pending[v_part] := (v_pending[v_part] + v_units);
          v_digest := ((((v_digest * 31) + (7 * v_units)) + v_day) mod 16777213);
        end;
        v_digest := (((((v_digest * 31) + (17 * (v_demand - v_provided))) + v_stock[v_part]) + v_part) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
