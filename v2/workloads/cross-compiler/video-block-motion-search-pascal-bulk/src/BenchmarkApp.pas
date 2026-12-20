library BenchmarkApp;

{$mode objfpc}

var
  v_first_frame: array[0..3071] of LongInt;
  v_second_frame: array[0..3071] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_pair_id, v_sample, v_y, v_x, v_sx, v_sy, v_vertical, v_winner, v_mv, v_horizontal, v_fx, v_fy, v_error_value, v_j, v_i, v_diff, v_dx, v_dy: LongInt;
begin
  FillChar(v_first_frame, SizeOf(v_first_frame), 0);
  FillChar(v_second_frame, SizeOf(v_second_frame), 0);
    v_digest := 17;
    v_pair_id := 0;
    while (v_pair_id < 18) do begin
      v_sample := 0;
      while (v_sample < 3072) do begin
        v_y := (v_sample div 64);
        v_x := (v_sample mod 64);
        v_first_frame[v_sample] := (((((v_x * 97) + (v_y * 131)) + (((v_x div 9) * (v_y div 7)) * 43)) + (v_pair_id * 19)) mod 256);
        v_sample := (v_sample + 1);
      end;
      v_sample := 0;
      while (v_sample < 3072) do begin
        v_y := (v_sample div 64);
        v_x := (v_sample mod 64);
        v_sx := (((((v_x + 64) + ((v_x div 21) * 2)) - (v_pair_id mod 5)) - 1) mod 64);
        v_sy := (((((v_y + 48) + ((v_y div 17) * 3)) - (v_pair_id mod 7)) - 1) mod 48);
        v_second_frame[v_sample] := ((v_first_frame[((v_sy * 64) + v_sx)] + (((v_sample * 17) + (v_pair_id * 19)) mod 7)) mod 256);
        v_sample := (v_sample + 1);
      end;
      v_y := 4;
      while (v_y < 36) do begin
        v_x := 4;
        while (v_x < 52) do begin
          v_vertical := 0;
          v_winner := 100000;
          v_mv := 0;
          while (v_vertical < 9) do begin
            v_horizontal := 0;
            while (v_horizontal < 9) do begin
              v_fx := ((v_x + v_horizontal) - 4);
              v_fy := ((v_y + v_vertical) - 4);
              v_error_value := 0;
              v_j := 0;
              while (v_j < 8) do begin
                v_i := 0;
                while (v_i < 8) do begin
                  v_diff := (v_first_frame[((((v_fy + v_j) * 64) + v_fx) + v_i)] - v_second_frame[((((v_y + v_j) * 64) + v_x) + v_i)]);
                  if (v_diff < 0) then begin
                    v_diff := (0 - v_diff);
                  end;
                  v_error_value := (v_error_value + v_diff);
                  v_i := (v_i + 1);
                end;
                v_j := (v_j + 1);
              end;
              v_dx := (v_horizontal - 4);
              v_dy := (v_vertical - 4);
              v_error_value := (((v_error_value * 17) + (v_dx * v_dx)) + (v_dy * v_dy));
              if (v_error_value < v_winner) then begin
                v_winner := v_error_value;
                v_mv := ((9 * v_vertical) + v_horizontal);
              end;
              v_horizontal := (v_horizontal + 1);
            end;
            v_vertical := (v_vertical + 1);
          end;
          v_digest := v_mix(v_digest, v_mv);
          v_digest := v_mix(v_digest, v_winner);
          v_x := (v_x + 8);
        end;
        v_y := (v_y + 8);
      end;
      v_pair_id := (v_pair_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
