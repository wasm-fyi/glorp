library BenchmarkApp;

{$mode objfpc}

var
  v_energy: array[0..191] of LongInt;
  v_price: array[0..192] of LongInt;
  v_cheaper: array[0..192] of LongInt;
  v_station_stack: array[0..192] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_route, v_i, v_capacity, v_used, v_dropping, v_ahead, v_stored, v_expense, v_desired, v_j: LongInt;
begin
  FillChar(v_energy, SizeOf(v_energy), 0);
  FillChar(v_price, SizeOf(v_price), 0);
  FillChar(v_cheaper, SizeOf(v_cheaper), 0);
  FillChar(v_station_stack, SizeOf(v_station_stack), 0);
    v_digest := 17;
    v_route := 0;
    while (v_route < 32) do begin
      v_i := 0;
      v_capacity := (30 + (v_route mod 11));
      while (v_i < 192) do begin
        v_energy[v_i] := (2 + ((((v_i * 17) + (v_route * 11)) + ((v_i div 9) * 23)) mod 13));
        v_price[v_i] := (3 + ((((v_i * 31) + (v_route * 23)) + ((v_i div 11) * 17)) mod 113));
        v_i := (v_i + 1);
      end;
      v_price[192] := 0;
      v_station_stack[0] := 192;
      v_used := 1;
      v_i := 192;
      while (v_i > 0) do begin
        v_i := (v_i - 1);
        v_dropping := 1;
        while ((v_used > 0) and (v_dropping > 0)) do begin
          v_ahead := v_station_stack[(v_used - 1)];
          if (v_price[v_ahead] >= v_price[v_i]) then begin
            v_used := (v_used - 1);
          end else begin
            v_dropping := 0;
          end;
        end;
        v_cheaper[v_i] := v_station_stack[(v_used - 1)];
        v_station_stack[v_used] := v_i;
        v_used := (v_used + 1);
      end;
      v_stored := 0;
      v_expense := 0;
      v_i := 0;
      while (v_i < 192) do begin
        v_desired := 0;
        v_j := v_i;
        while ((v_j < v_cheaper[v_i]) and (v_desired < v_capacity)) do begin
          v_desired := (v_desired + v_energy[v_j]);
          v_j := (v_j + 1);
        end;
        if (v_desired > v_capacity) then begin
          v_desired := v_capacity;
        end;
        if (v_desired > v_stored) then begin
          v_expense := (v_expense + ((v_desired - v_stored) * v_price[v_i]));
          v_stored := v_desired;
        end;
        v_stored := (v_stored - v_energy[v_i]);
        v_i := (v_i + 1);
      end;
      v_digest := v_mix(v_digest, v_expense);
      v_route := (v_route + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
