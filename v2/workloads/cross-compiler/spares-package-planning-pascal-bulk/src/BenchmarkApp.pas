library BenchmarkApp;

{$mode objfpc}

var
  v_optimal: array[0..768] of LongInt;
  v_pending_cost: array[0..768] of LongInt;
  v_picks: array[0..3844] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_center, v_demand, v_pack_kind, v_units, v_postage, v_stock, v_count, v_balance, v_best, v_best_count, v_proposed, v_index, v_candidate, v_chosen, v_min_cost, v_fee: LongInt;
begin
  FillChar(v_optimal, SizeOf(v_optimal), 0);
  FillChar(v_pending_cost, SizeOf(v_pending_cost), 0);
  FillChar(v_picks, SizeOf(v_picks), 0);
    v_digest := 17;
    v_center := 0;
    while (v_center < 28) do begin
      v_demand := 0;
      while (v_demand <= 768) do begin
        v_optimal[v_demand] := 999999;
        v_demand := (v_demand + 1);
      end;
      v_optimal[0] := 0;
      v_pack_kind := 0;
      while (v_pack_kind < 5) do begin
        v_units := (11 + (((v_pack_kind * 23) + (v_center * 7)) mod 43));
        v_postage := ((v_units * (4 + v_pack_kind)) + (((v_center * 31) + (v_pack_kind * 19)) mod 53));
        v_stock := (6 + (((v_center * 17) + (v_pack_kind * 23)) mod 12));
        v_demand := 0;
        while (v_demand <= 768) do begin
          v_count := 0;
          v_balance := v_demand;
          v_best := 999999;
          v_best_count := 0;
          while ((v_balance >= 0) and (v_count <= v_stock)) do begin
            v_proposed := (v_optimal[v_balance] + (v_count * v_postage));
            if (v_proposed < v_best) then begin
              v_best := v_proposed;
              v_best_count := v_count;
            end;
            v_balance := (v_balance - v_units);
            v_count := (v_count + 1);
          end;
          v_pending_cost[v_demand] := v_best;
          v_picks[((v_pack_kind * 769) + v_demand)] := v_best_count;
          v_demand := (v_demand + 1);
        end;
        v_demand := 0;
        while (v_demand <= 768) do begin
          v_optimal[v_demand] := v_pending_cost[v_demand];
          v_demand := (v_demand + 1);
        end;
        v_pack_kind := (v_pack_kind + 1);
      end;
      v_index := 0;
      while (v_index < 80) do begin
        v_demand := (60 + (((v_index * 17) + (v_center * 13)) mod 654));
        v_candidate := v_demand;
        v_chosen := v_demand;
        v_min_cost := 999999;
        while (v_candidate <= (v_demand + 24)) do begin
          v_fee := (v_optimal[v_candidate] + (13 * (v_candidate - v_demand)));
          if (v_fee < v_min_cost) then begin
            v_min_cost := v_fee;
            v_chosen := v_candidate;
          end;
          v_candidate := (v_candidate + 1);
        end;
        v_digest := v_mix(v_digest, v_min_cost);
        v_digest := v_mix(v_digest, v_chosen);
        if (v_min_cost < 999999) then begin
          v_pack_kind := 5;
          while (v_pack_kind > 0) do begin
            v_pack_kind := (v_pack_kind - 1);
            v_count := v_picks[((v_pack_kind * 769) + v_chosen)];
            v_digest := v_mix(v_digest, v_count);
            v_units := (11 + (((v_pack_kind * 23) + (v_center * 7)) mod 43));
            v_chosen := (v_chosen - (v_count * v_units));
          end;
        end;
        v_index := (v_index + 1);
      end;
      v_center := (v_center + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
