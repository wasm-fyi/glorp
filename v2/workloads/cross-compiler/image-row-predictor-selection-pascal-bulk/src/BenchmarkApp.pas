library BenchmarkApp;

{$mode objfpc}

var
  v_original: array[0..4095] of LongInt;
  v_residuals: array[0..4095] of LongInt;
  v_restored: array[0..4095] of LongInt;
  v_modes: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_image_predictor(v_mode: LongInt; v_a: LongInt; v_b: LongInt; v_c: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_image_predictor(v_mode: LongInt; v_a: LongInt; v_b: LongInt; v_c: LongInt): LongInt;
var
  v_value, v_guess, v_da, v_db, v_dc: LongInt;
begin
    v_value := 0;
    if (v_mode = 1) then begin
      v_value := v_a;
    end else if (v_mode = 2) then begin
      v_value := v_b;
    end else if (v_mode = 3) then begin
      v_value := ((v_a + v_b) div 2);
    end else if (v_mode = 4) then begin
      v_guess := ((v_a + v_b) - v_c);
      v_da := (v_guess - v_a);
      v_db := (v_guess - v_b);
      v_dc := (v_guess - v_c);
      if (v_da < 0) then begin
        v_da := (0 - v_da);
      end;
      if (v_db < 0) then begin
        v_db := (0 - v_db);
      end;
      if (v_dc < 0) then begin
        v_dc := (0 - v_dc);
      end;
      v_value := v_c;
      if ((v_da <= v_db) and (v_da <= v_dc)) then begin
        v_value := v_a;
      end else if (v_db <= v_dc) then begin
        v_value := v_b;
      end;
    end;
    Exit(v_value);
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_pixel, v_x, v_y, v_pattern, v_row, v_mode, v_chosen, v_winning, v_col, v_cost, v_a, v_b, v_c, v_prediction, v_error_value: LongInt;
begin
  FillChar(v_original, SizeOf(v_original), 0);
  FillChar(v_residuals, SizeOf(v_residuals), 0);
  FillChar(v_restored, SizeOf(v_restored), 0);
  FillChar(v_modes, SizeOf(v_modes), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 24) do begin
      v_pixel := 0;
      while (v_pixel < 4096) do begin
        v_x := (v_pixel mod 64);
        v_y := (v_pixel div 64);
        v_pattern := (((((v_x * 31) + (v_y * 43)) + (((v_x div 9) * (v_y div 7)) * 71)) + (v_frame * 41)) mod 256);
        if (((((v_x div 16) + (v_y div 17)) + v_frame) mod 3) = 0) then begin
          v_pattern := ((((v_x * 13) + (v_y * 7)) + (v_frame * 17)) mod 256);
        end;
        v_original[v_pixel] := v_pattern;
        v_pixel := (v_pixel + 1);
      end;
      v_row := 0;
      while (v_row < 64) do begin
        v_mode := 0;
        v_chosen := 0;
        v_winning := 100000;
        while (v_mode < 5) do begin
          v_col := 0;
          v_cost := 0;
          while (v_col < 64) do begin
            v_pixel := ((v_row * 64) + v_col);
            v_a := 0;
            v_b := 0;
            v_c := 0;
            if (v_col > 0) then begin
              v_a := v_original[(v_pixel - 1)];
            end;
            if (v_row > 0) then begin
              v_b := v_original[(v_pixel - 64)];
              if (v_col > 0) then begin
                v_c := v_original[(v_pixel - 65)];
              end;
            end;
            v_prediction := v_image_predictor(v_mode, v_a, v_b, v_c);
            v_error_value := (((v_original[v_pixel] - v_prediction) + 256) mod 256);
            if (v_error_value > 127) then begin
              v_error_value := (256 - v_error_value);
            end;
            v_cost := (v_cost + v_error_value);
            v_col := (v_col + 1);
          end;
          if (v_cost < v_winning) then begin
            v_winning := v_cost;
            v_chosen := v_mode;
          end;
          v_mode := (v_mode + 1);
        end;
        v_modes[v_row] := v_chosen;
        v_digest := v_mix(v_digest, v_chosen);
        v_col := 0;
        while (v_col < 64) do begin
          v_pixel := ((v_row * 64) + v_col);
          v_a := 0;
          v_b := 0;
          v_c := 0;
          if (v_col > 0) then begin
            v_a := v_original[(v_pixel - 1)];
          end;
          if (v_row > 0) then begin
            v_b := v_original[(v_pixel - 64)];
            if (v_col > 0) then begin
              v_c := v_original[(v_pixel - 65)];
            end;
          end;
          v_prediction := v_image_predictor(v_chosen, v_a, v_b, v_c);
          v_residuals[v_pixel] := (((v_original[v_pixel] - v_prediction) + 256) mod 256);
          v_col := (v_col + 1);
        end;
        v_row := (v_row + 1);
      end;
      v_pixel := 0;
      while (v_pixel < 4096) do begin
        v_a := 0;
        v_b := 0;
        v_c := 0;
        if ((v_pixel mod 64) > 0) then begin
          v_a := v_restored[(v_pixel - 1)];
        end;
        if (v_pixel >= 64) then begin
          v_b := v_restored[(v_pixel - 64)];
          if ((v_pixel mod 64) > 0) then begin
            v_c := v_restored[(v_pixel - 65)];
          end;
        end;
        v_mode := v_modes[(v_pixel div 64)];
        v_prediction := v_image_predictor(v_mode, v_a, v_b, v_c);
        v_restored[v_pixel] := ((v_residuals[v_pixel] + v_prediction) mod 256);
        v_digest := v_mix(v_digest, v_restored[v_pixel]);
        v_pixel := (v_pixel + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
