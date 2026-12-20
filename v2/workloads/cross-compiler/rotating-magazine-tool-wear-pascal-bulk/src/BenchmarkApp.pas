library BenchmarkApp;

{$mode objfpc}

var
  v_wear: array[0..71] of LongInt;
  v_installed: array[0..71] of LongInt;
  v_renewals: array[0..11] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_batch, v_tool, v_band, v_operation, v_cursor, v_service_time, v_depth, v_distance, v_found: LongInt;
begin
  FillChar(v_wear, SizeOf(v_wear), 0);
  FillChar(v_installed, SizeOf(v_installed), 0);
  FillChar(v_renewals, SizeOf(v_renewals), 0);
    v_digest := 17;
    v_batch := 0;
    while (v_batch < 34) do begin
      v_tool := 0;
      while (v_tool < 72) do begin
        v_wear[v_tool] := 0;
        v_installed[v_tool] := 0;
        v_tool := (v_tool + 1);
      end;
      v_band := 0;
      while (v_band < 12) do begin
        v_renewals[v_band] := 0;
        v_band := (v_band + 1);
      end;
      v_operation := 0;
      v_cursor := (v_batch mod 72);
      v_service_time := 0;
      while (v_operation < 2550) do begin
        v_band := ((((29 * v_operation) + (7 * (v_operation div 11))) + (5 * v_batch)) mod 12);
        v_depth := (2 + (((31 * v_operation) + (3 * v_batch)) mod 35));
        v_distance := 0;
        v_found := 0;
        while ((v_distance < 72) and (v_found = 0)) do begin
          v_tool := ((v_cursor + v_distance) mod 72);
          if ((v_tool mod 12) = v_band) then begin
            if ((v_wear[v_tool] + v_depth) < 210) then begin
              v_wear[v_tool] := (v_wear[v_tool] + v_depth);
              v_installed[v_tool] := (v_installed[v_tool] + 1);
              v_cursor := v_tool;
              v_service_time := ((v_service_time + v_distance) + v_depth);
              v_found := 1;
            end else begin
              v_wear[v_tool] := 0;
              v_renewals[v_band] := (v_renewals[v_band] + 1);
              v_service_time := ((v_service_time + 23) + v_distance);
            end;
          end;
          v_distance := (v_distance + 1);
        end;
        v_operation := (v_operation + 1);
      end;
      v_band := 0;
      while (v_band < 12) do begin
        v_digest := v_mix(v_digest, v_renewals[v_band]);
        v_band := (v_band + 1);
      end;
      v_tool := 0;
      while (v_tool < 72) do begin
        v_digest := v_mix(v_digest, (v_installed[v_tool] + v_wear[v_tool]));
        v_tool := (v_tool + 1);
      end;
      v_digest := v_mix(v_digest, v_service_time);
      v_batch := (v_batch + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
