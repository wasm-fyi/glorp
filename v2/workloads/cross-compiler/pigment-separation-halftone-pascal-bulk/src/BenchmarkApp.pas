library BenchmarkApp;

{$mode objfpc}

var
  v_current_error: array[0..99] of LongInt;
  v_next_error: array[0..99] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_plate, v_pad, v_row, v_x, v_direction, v_density, v_col, v_target, v_corrected, v_dot_level, v_error_value: LongInt;
begin
  FillChar(v_current_error, SizeOf(v_current_error), 0);
  FillChar(v_next_error, SizeOf(v_next_error), 0);
    v_digest := 17;
    v_plate := 0;
    while (v_plate < 16) do begin
      v_pad := 0;
      while (v_pad < 100) do begin
        v_current_error[v_pad] := 0;
        v_pad := (v_pad + 1);
      end;
      v_row := 0;
      while (v_row < 86) do begin
        v_pad := 0;
        while (v_pad < 100) do begin
          v_next_error[v_pad] := 0;
          v_pad := (v_pad + 1);
        end;
        v_x := 0;
        v_direction := 1;
        if ((v_row mod 2) = 1) then begin
          v_direction := (-1);
        end;
        v_density := 0;
        while (v_x < 96) do begin
          v_col := (v_x + 2);
          if (v_direction < 0) then begin
            v_col := (97 - v_x);
          end;
          v_target := (172 + (((((103 * v_col) + (131 * v_row)) + (97 * v_plate)) + (v_col * v_row)) mod 682));
          v_corrected := (v_target + (v_current_error[v_col] div 16));
          v_dot_level := 0;
          if (v_corrected > 500) then begin
            v_dot_level := 1000;
            v_density := ((v_density + 1) + (v_col mod 7));
          end;
          v_error_value := (v_corrected - v_dot_level);
          v_current_error[(v_col + v_direction)] := (v_current_error[(v_col + v_direction)] + (7 * v_error_value));
          v_next_error[(v_col - v_direction)] := (v_next_error[(v_col - v_direction)] + (3 * v_error_value));
          v_next_error[v_col] := (v_next_error[v_col] + (5 * v_error_value));
          v_next_error[(v_col + v_direction)] := (v_next_error[(v_col + v_direction)] + v_error_value);
          v_x := (v_x + 1);
        end;
        v_pad := 0;
        while (v_pad < 100) do begin
          v_current_error[v_pad] := v_next_error[v_pad];
          v_pad := (v_pad + 1);
        end;
        v_digest := v_mix(v_digest, v_density);
        v_row := (v_row + 1);
      end;
      v_plate := (v_plate + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
