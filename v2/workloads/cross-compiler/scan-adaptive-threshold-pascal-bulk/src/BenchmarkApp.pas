library BenchmarkApp;

{$mode objfpc}

var
  v_summed: array[0..6304] of LongInt;
  v_squared: array[0..6304] of LongInt;
  v_sampled: array[0..6143] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scan_id, v_x, v_y, v_row_sum, v_row_square, v_pixel, v_run, v_left, v_right, v_top, v_bottom, v_area, v_ul, v_ur, v_ll, v_lr, v_local_sum, v_local_square, v_avg, v_spread, v_cut: LongInt;
begin
  FillChar(v_summed, SizeOf(v_summed), 0);
  FillChar(v_squared, SizeOf(v_squared), 0);
  FillChar(v_sampled, SizeOf(v_sampled), 0);
    v_digest := 17;
    v_scan_id := 0;
    while (v_scan_id < 32) do begin
      v_x := 0;
      while (v_x < 97) do begin
        v_summed[v_x] := 0;
        v_squared[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_y := 0;
      while (v_y < 64) do begin
        v_row_sum := 0;
        v_row_square := 0;
        v_summed[((v_y + 1) * 97)] := 0;
        v_squared[((v_y + 1) * 97)] := 0;
        v_x := 0;
        while (v_x < 96) do begin
          v_pixel := (126 + ((((v_x * 13) + (19 * (v_y div 11))) + (7 * v_scan_id)) mod 113));
          if ((((v_x + (v_y * 7)) + ((v_scan_id div 2) * 13)) mod 31) < 8) then begin
            v_pixel := ((v_pixel div 3) + ((v_x * v_y) mod 19));
          end;
          v_sampled[((v_y * 96) + v_x)] := v_pixel;
          v_row_sum := (v_row_sum + v_pixel);
          v_row_square := (v_row_square + (v_pixel * v_pixel));
          v_summed[((((v_y + 1) * 97) + v_x) + 1)] := (v_row_sum + v_summed[(((v_y * 97) + v_x) + 1)]);
          v_squared[((((v_y + 1) * 97) + v_x) + 1)] := (v_row_square + v_squared[(((v_y * 97) + v_x) + 1)]);
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_y := 0;
      while (v_y < 64) do begin
        v_x := 0;
        v_run := 0;
        while (v_x < 96) do begin
          v_left := 0;
          v_right := 96;
          v_top := 0;
          v_bottom := 64;
          if (v_x >= 5) then begin
            v_left := (v_x - 5);
          end;
          if (v_x < 90) then begin
            v_right := (v_x + 6);
          end;
          if (v_y >= 4) then begin
            v_top := (v_y - 4);
          end;
          if (v_y < 59) then begin
            v_bottom := (v_y + 5);
          end;
          v_area := ((v_right - v_left) * (v_bottom - v_top));
          v_ul := ((v_top * 97) + v_left);
          v_ur := ((v_top * 97) + v_right);
          v_ll := ((v_bottom * 97) + v_left);
          v_lr := ((v_bottom * 97) + v_right);
          v_local_sum := (((v_summed[v_lr] + v_summed[v_ul]) - v_summed[v_ur]) - v_summed[v_ll]);
          v_local_square := (((v_squared[v_lr] + v_squared[v_ul]) - v_squared[v_ur]) - v_squared[v_ll]);
          v_avg := (v_local_sum div v_area);
          v_spread := ((v_local_square div v_area) - (v_avg * v_avg));
          v_cut := (v_avg - 9);
          if (v_spread > 2600) then begin
            v_cut := (v_avg - 18);
          end;
          if (v_sampled[((v_y * 96) + v_x)] < v_cut) then begin
            v_run := (v_run + 1);
          end else if (v_run > 0) then begin
            v_digest := v_mix(v_digest, (((v_x - v_run) * 128) + v_run));
            v_run := 0;
          end;
          v_x := (v_x + 1);
        end;
        if (v_run > 0) then begin
          v_digest := v_mix(v_digest, (((96 - v_run) * 128) + v_run));
        end;
        v_digest := v_mix(v_digest, (16384 + v_y));
        v_y := (v_y + 1);
      end;
      v_scan_id := (v_scan_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
