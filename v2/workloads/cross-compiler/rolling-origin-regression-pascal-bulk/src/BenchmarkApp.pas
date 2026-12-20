library BenchmarkApp;

{$mode objfpc}

var
  v_past_input: array[0..88] of LongInt;
  v_past_output: array[0..88] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_channel, v_n, v_slot, v_sx, v_sy, v_sxx, v_sxy, v_t, v_input_value, v_response, v_variance, v_covariance, v_slope, v_center, v_origin, v_forecast, v_deviation, v_old_x, v_old_y: LongInt;
begin
  FillChar(v_past_input, SizeOf(v_past_input), 0);
  FillChar(v_past_output, SizeOf(v_past_output), 0);
    v_digest := 17;
    v_channel := 0;
    while (v_channel < 32) do begin
      v_n := 0;
      v_slot := 0;
      v_sx := 0;
      v_sy := 0;
      v_sxx := 0;
      v_sxy := 0;
      v_t := 0;
      while (v_t < 8192) do begin
        v_input_value := ((((v_t * 37) + (v_channel * 13)) + ((v_t div 41) * 17)) mod 128);
        v_response := ((160 + (v_input_value * (4 + (((v_t div 641) + v_channel) mod 5)))) + (((v_t * 113) + (v_channel * 31)) mod 61));
        if (v_n > 4) then begin
          v_variance := ((v_n * v_sxx) - (v_sx * v_sx));
          v_covariance := ((v_n * v_sxy) - (v_sx * v_sy));
          v_slope := 0;
          if (v_variance > 0) then begin
            v_slope := ((4 * v_covariance) div v_variance);
          end;
          v_center := (v_sy div v_n);
          v_origin := (v_sx div v_n);
          v_forecast := (v_center + ((v_slope * (v_input_value - v_origin)) div 4));
          v_deviation := (v_response - v_forecast);
          if (v_deviation < 0) then begin
            v_deviation := (0 - v_deviation);
          end;
          v_digest := v_mix(v_digest, (((v_deviation * 31) + (4 * v_forecast)) + 8192));
        end;
        if (v_n = 89) then begin
          v_old_x := v_past_input[v_slot];
          v_old_y := v_past_output[v_slot];
          v_sx := (v_sx - v_old_x);
          v_sy := (v_sy - v_old_y);
          v_sxx := (v_sxx - (v_old_x * v_old_x));
          v_sxy := (v_sxy - (v_old_x * v_old_y));
        end else begin
          v_n := (v_n + 1);
        end;
        v_past_input[v_slot] := v_input_value;
        v_past_output[v_slot] := v_response;
        v_sx := (v_sx + v_input_value);
        v_sy := (v_sy + v_response);
        v_sxx := (v_sxx + (v_input_value * v_input_value));
        v_sxy := (v_sxy + (v_input_value * v_response));
        v_slot := ((v_slot + 1) mod 89);
        v_t := (v_t + 1);
      end;
      v_channel := (v_channel + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
