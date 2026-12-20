library BenchmarkApp;

{$mode objfpc}

var
  v_head_at: array[0..512] of LongInt;
  v_next_event: array[0..1536] of LongInt;
  v_height_of: array[0..1536] of LongInt;
  v_population: array[0..256] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_facility, v_x, v_elevation, v_item, v_left, v_right, v_open_edge, v_close_edge, v_peak, v_previous, v_filled_area, v_event_id: LongInt;
begin
  FillChar(v_head_at, SizeOf(v_head_at), 0);
  FillChar(v_next_event, SizeOf(v_next_event), 0);
  FillChar(v_height_of, SizeOf(v_height_of), 0);
  FillChar(v_population, SizeOf(v_population), 0);
    v_digest := 17;
    v_facility := 0;
    while (v_facility < 30) do begin
      v_x := 0;
      while (v_x <= 512) do begin
        v_head_at[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_elevation := 0;
      while (v_elevation <= 256) do begin
        v_population[v_elevation] := 0;
        v_elevation := (v_elevation + 1);
      end;
      v_item := 0;
      while (v_item < 768) do begin
        v_left := ((((v_item * 131) + ((v_item div 29) * 17)) + (v_facility * 67)) mod 512);
        v_right := ((v_left + 2) + (((v_item * 17) + (v_facility * 23)) mod 57));
        if (v_right > 512) then begin
          v_right := 512;
        end;
        v_elevation := (1 + ((((v_item * 31) + ((v_item div 17) * 7)) + (v_facility * 43)) mod 256));
        v_open_edge := ((v_item * 2) + 1);
        v_close_edge := (v_open_edge + 1);
        v_next_event[v_open_edge] := v_head_at[v_left];
        v_height_of[v_open_edge] := v_elevation;
        v_head_at[v_left] := v_open_edge;
        v_next_event[v_close_edge] := v_head_at[v_right];
        v_height_of[v_close_edge] := v_elevation;
        v_head_at[v_right] := v_close_edge;
        v_item := (v_item + 1);
      end;
      v_x := 0;
      v_peak := 0;
      v_previous := 0;
      v_filled_area := 0;
      while (v_x <= 512) do begin
        v_event_id := v_head_at[v_x];
        while (v_event_id > 0) do begin
          v_elevation := v_height_of[v_event_id];
          if ((v_event_id mod 2) = 1) then begin
            v_population[v_elevation] := (v_population[v_elevation] + 1);
            if (v_elevation > v_peak) then begin
              v_peak := v_elevation;
            end;
          end else begin
            v_population[v_elevation] := (v_population[v_elevation] - 1);
          end;
          v_event_id := v_next_event[v_event_id];
        end;
        while ((v_peak > 0) and (v_population[v_peak] = 0)) do begin
          v_peak := (v_peak - 1);
        end;
        if (v_peak <> v_previous) then begin
          v_digest := v_mix(v_digest, v_x);
          v_digest := v_mix(v_digest, v_peak);
          v_previous := v_peak;
        end;
        v_filled_area := (v_filled_area + v_peak);
        v_x := (v_x + 1);
      end;
      v_digest := v_mix(v_digest, v_filled_area);
      v_facility := (v_facility + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
