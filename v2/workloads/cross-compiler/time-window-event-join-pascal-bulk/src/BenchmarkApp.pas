library BenchmarkApp;

{$mode objfpc}

var
  v_timestamps: array[0..3071] of LongInt;
  v_codes: array[0..3071] of LongInt;
  v_amounts: array[0..3071] of LongInt;
  v_active: array[0..95] of LongInt;
  v_total_value: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scenario, v_key, v_sensor_time, v_item, v_lower, v_upper, v_query_time, v_query_id, v_until, v_after, v_adding, v_removing: LongInt;
begin
  FillChar(v_timestamps, SizeOf(v_timestamps), 0);
  FillChar(v_codes, SizeOf(v_codes), 0);
  FillChar(v_amounts, SizeOf(v_amounts), 0);
  FillChar(v_active, SizeOf(v_active), 0);
  FillChar(v_total_value, SizeOf(v_total_value), 0);
    v_digest := 17;
    v_scenario := 0;
    while (v_scenario < 35) do begin
      v_key := 0;
      while (v_key < 96) do begin
        v_active[v_key] := 0;
        v_total_value[v_key] := 0;
        v_key := (v_key + 1);
      end;
      v_sensor_time := 0;
      v_item := 0;
      while (v_item < 3072) do begin
        v_sensor_time := (v_sensor_time + ((((v_item * 17) + (v_scenario * 23)) + ((v_item div 19) * 31)) mod 9));
        v_timestamps[v_item] := v_sensor_time;
        v_codes[v_item] := ((((v_item * 119) + (v_scenario * 61)) + ((v_item div 13) * 31)) mod 96);
        v_amounts[v_item] := (2 + (((v_item * 97) + (v_scenario * 23)) mod 193));
        v_item := (v_item + 1);
      end;
      v_lower := 0;
      v_upper := 0;
      v_query_time := 0;
      v_query_id := 0;
      while (v_query_id < 2048) do begin
        v_query_time := (v_query_time + ((((v_query_id * 29) + (v_scenario * 47)) + ((v_query_id div 17) * 13)) mod 13));
        v_until := (v_query_time + 15);
        v_after := (v_query_time - 35);
        v_adding := 1;
        while ((v_upper < 3072) and (v_adding > 0)) do begin
          if (v_timestamps[v_upper] <= v_until) then begin
            v_key := v_codes[v_upper];
            v_active[v_key] := (v_active[v_key] + 1);
            v_total_value[v_key] := (v_total_value[v_key] + v_amounts[v_upper]);
            v_upper := (v_upper + 1);
          end else begin
            v_adding := 0;
          end;
        end;
        v_removing := 1;
        while ((v_lower < v_upper) and (v_removing > 0)) do begin
          if (v_timestamps[v_lower] < v_after) then begin
            v_key := v_codes[v_lower];
            v_active[v_key] := (v_active[v_key] - 1);
            v_total_value[v_key] := (v_total_value[v_key] - v_amounts[v_lower]);
            v_lower := (v_lower + 1);
          end else begin
            v_removing := 0;
          end;
        end;
        v_key := ((((v_query_id * 71) + ((v_query_id div 9) * 41)) + (v_scenario * 131)) mod 96);
        v_digest := v_mix(v_digest, v_active[v_key]);
        v_digest := v_mix(v_digest, v_total_value[v_key]);
        v_query_id := (v_query_id + 1);
      end;
      v_scenario := (v_scenario + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
