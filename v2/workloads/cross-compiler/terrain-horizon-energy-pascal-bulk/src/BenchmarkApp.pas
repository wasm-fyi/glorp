library BenchmarkApp;

{$mode objfpc}

var
  v_ground: array[0..3071] of LongInt;
  v_exposed: array[0..3071] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_latitude, v_pos, v_x, v_y, v_direction, v_slope, v_lines, v_steps, v_line_id, v_step_id, v_skyline, v_projection: LongInt;
begin
  FillChar(v_ground, SizeOf(v_ground), 0);
  FillChar(v_exposed, SizeOf(v_exposed), 0);
    v_digest := 17;
    v_latitude := 0;
    while (v_latitude < 24) do begin
      v_pos := 0;
      while (v_pos < 3072) do begin
        v_x := (v_pos mod 64);
        v_y := (v_pos div 64);
        v_ground[v_pos] := ((45 + (((((v_x div 5) * (v_y div 7)) * 19) + (v_latitude * 53)) mod 173)) + ((((v_x * 31) + (v_y * 13)) + (v_latitude * 37)) mod 57));
        v_exposed[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_direction := 0;
      while (v_direction < 4) do begin
        v_slope := (3 + (((v_direction * 13) + (v_latitude * 19)) mod 27));
        v_lines := 48;
        v_steps := 64;
        if (v_direction > 1) then begin
          v_lines := 64;
          v_steps := 48;
        end;
        v_line_id := 0;
        while (v_line_id < v_lines) do begin
          v_step_id := 0;
          v_skyline := 0;
          while (v_step_id < v_steps) do begin
            v_pos := ((v_line_id * 64) + v_step_id);
            if (v_direction = 1) then begin
              v_pos := (((v_line_id * 64) + 63) - v_step_id);
            end else if (v_direction = 2) then begin
              v_pos := ((64 * v_step_id) + v_line_id);
            end else if (v_direction = 3) then begin
              v_pos := ((64 * (47 - v_step_id)) + v_line_id);
            end;
            v_projection := ((v_ground[v_pos] * 16) + (v_slope * v_step_id));
            if (v_projection >= v_skyline) then begin
              v_exposed[v_pos] := ((v_exposed[v_pos] + 20) + v_slope);
              v_skyline := v_projection;
            end;
            v_step_id := (v_step_id + 1);
          end;
          v_line_id := (v_line_id + 1);
        end;
        v_direction := (v_direction + 1);
      end;
      v_pos := 0;
      while (v_pos < 3072) do begin
        v_digest := v_mix(v_digest, v_exposed[v_pos]);
        v_pos := (v_pos + 1);
      end;
      v_latitude := (v_latitude + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
