library BenchmarkApp;

{$mode objfpc}

var
  v_required: array[0..511] of LongInt;
  v_stock: array[0..511] of LongInt;
  v_ordered: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_forecast, v_item, v_missing, v_lot, v_amount, v_requirement, v_count, v_component_id, v_units, v_projected: LongInt;
begin
  FillChar(v_required, SizeOf(v_required), 0);
  FillChar(v_stock, SizeOf(v_stock), 0);
  FillChar(v_ordered, SizeOf(v_ordered), 0);
    v_digest := 17;
    v_forecast := 0;
    while (v_forecast < 40) do begin
      v_item := 0;
      while (v_item < 512) do begin
        v_required[v_item] := 0;
        if (v_item > 463) then begin
          v_required[v_item] := (20 + (((v_item * 71) + (v_forecast * 31)) mod 127));
        end;
        v_stock[v_item] := ((((v_item * 31) + ((v_item div 19) * 17)) + (v_forecast * 43)) mod 93);
        v_ordered[v_item] := 0;
        v_item := (v_item + 1);
      end;
      v_item := 512;
      while (v_item > 0) do begin
        v_item := (v_item - 1);
        v_missing := (v_required[v_item] - v_stock[v_item]);
        if (v_missing > 0) then begin
          v_lot := (3 + (((v_item * 13) + (v_forecast * 11)) mod 41));
          v_amount := ((((v_missing + v_lot) - 1) div v_lot) * v_lot);
          v_ordered[v_item] := (v_amount mod 1000003);
          if (v_item > 0) then begin
            v_requirement := 0;
            v_count := (1 + (((v_item * 97) + (v_forecast * 31)) mod 5));
            while (v_requirement < v_count) do begin
              v_component_id := ((((v_item * (17 + (v_requirement * 31))) + (v_forecast * 19)) + ((v_item div 11) * 7)) mod v_item);
              v_units := (1 + ((((v_item * 31) + (v_requirement * 7)) + v_forecast) mod 5));
              v_projected := (v_required[v_component_id] + (v_amount * v_units));
              if (v_projected > 8000000) then begin
                v_projected := 8000000;
              end;
              v_required[v_component_id] := v_projected;
              v_requirement := (v_requirement + 1);
            end;
          end;
        end;
      end;
      v_item := 0;
      while (v_item < 512) do begin
        v_digest := v_mix(v_digest, v_ordered[v_item]);
        v_item := (v_item + 1);
      end;
      v_forecast := (v_forecast + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
