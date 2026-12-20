library BenchmarkApp;

{$mode objfpc}

var
  v_pixels: array[0..4095] of LongInt;
  v_weights: array[0..511] of LongInt;
  v_group_lo: array[0..15] of LongInt;
  v_group_hi: array[0..15] of LongInt;
  v_palette: array[0..15] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_index, v_x, v_y, v_r, v_g, v_b, v_packed, v_groups, v_selected, v_best, v_group_id, v_lo, v_hi, v_count, v_color, v_cost, v_left_count, v_sr, v_sg, v_sb, v_weight, v_distance, v_nearest, v_dr, v_dg, v_db, v_error_value: LongInt;
begin
  FillChar(v_pixels, SizeOf(v_pixels), 0);
  FillChar(v_weights, SizeOf(v_weights), 0);
  FillChar(v_group_lo, SizeOf(v_group_lo), 0);
  FillChar(v_group_hi, SizeOf(v_group_hi), 0);
  FillChar(v_palette, SizeOf(v_palette), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 28) do begin
      v_index := 0;
      while (v_index < 512) do begin
        v_weights[v_index] := 0;
        v_index := (v_index + 1);
      end;
      v_index := 0;
      while (v_index < 4096) do begin
        v_x := (v_index mod 64);
        v_y := (v_index div 64);
        v_r := (((((v_x div 9) + (v_y div 15)) + (v_frame * 31)) + (v_index mod 5)) mod 8);
        v_g := (((((v_y div 6) + (v_x div 11)) + (v_frame * 17)) + (v_index mod 7)) mod 8);
        v_b := (((((v_x div 11) + (v_y div 13)) + (v_frame * 13)) + (v_index mod 3)) mod 8);
        v_packed := (((v_r * 64) + (v_g * 8)) + v_b);
        v_pixels[v_index] := v_packed;
        v_weights[v_packed] := (v_weights[v_packed] + 1);
        v_index := (v_index + 1);
      end;
      v_group_lo[0] := 0;
      v_group_hi[0] := 511;
      v_groups := 1;
      while (v_groups < 16) do begin
        v_selected := 0;
        v_best := 0;
        v_group_id := 0;
        while (v_group_id < v_groups) do begin
          v_lo := v_group_lo[v_group_id];
          v_hi := v_group_hi[v_group_id];
          v_count := 0;
          v_color := v_lo;
          while (v_color <= v_hi) do begin
            v_count := (v_count + v_weights[v_color]);
            v_color := (v_color + 1);
          end;
          v_cost := (v_count * (v_hi - v_lo));
          if (v_cost > v_best) then begin
            v_best := v_cost;
            v_selected := v_group_id;
          end;
          v_group_id := (v_group_id + 1);
        end;
        v_lo := v_group_lo[v_selected];
        v_hi := v_group_hi[v_selected];
        v_count := 0;
        v_color := v_lo;
        while (v_color <= v_hi) do begin
          v_count := (v_count + v_weights[v_color]);
          v_color := (v_color + 1);
        end;
        v_color := v_lo;
        v_left_count := v_weights[v_color];
        while (((2 * v_left_count) < v_count) and (v_color < (v_hi - 1))) do begin
          v_color := (v_color + 1);
          v_left_count := (v_left_count + v_weights[v_color]);
        end;
        v_group_hi[v_selected] := v_color;
        v_group_lo[v_groups] := (v_color + 1);
        v_group_hi[v_groups] := v_hi;
        v_groups := (v_groups + 1);
      end;
      v_group_id := 0;
      while (v_group_id < v_groups) do begin
        v_color := v_group_lo[v_group_id];
        v_count := 0;
        v_sr := 0;
        v_sg := 0;
        v_sb := 0;
        while (v_color <= v_group_hi[v_group_id]) do begin
          v_weight := v_weights[v_color];
          v_count := (v_count + v_weight);
          v_sr := (v_sr + (v_weight * (v_color div 64)));
          v_sg := (v_sg + (v_weight * ((v_color div 8) mod 8)));
          v_sb := (v_sb + (v_weight * (v_color mod 8)));
          v_color := (v_color + 1);
        end;
        v_palette[v_group_id] := 0;
        if (v_count > 0) then begin
          v_palette[v_group_id] := ((((v_sr div v_count) * 64) + ((v_sg div v_count) * 8)) + (v_sb div v_count));
        end;
        v_digest := v_mix(v_digest, v_palette[v_group_id]);
        v_group_id := (v_group_id + 1);
      end;
      v_index := 0;
      while (v_index < 4096) do begin
        v_color := v_pixels[v_index];
        v_r := (v_color div 64);
        v_g := ((v_color div 8) mod 8);
        v_b := (v_color mod 8);
        v_distance := 1000;
        v_nearest := 0;
        v_group_id := 0;
        while (v_group_id < v_groups) do begin
          v_color := v_palette[v_group_id];
          v_dr := (v_r - (v_color div 64));
          v_dg := (v_g - ((v_color div 8) mod 8));
          v_db := (v_b - (v_color mod 8));
          v_error_value := ((((v_dr * v_dr) * 2) + ((v_dg * v_dg) * 3)) + (v_db * v_db));
          if (v_error_value < v_distance) then begin
            v_distance := v_error_value;
            v_nearest := v_group_id;
          end;
          v_group_id := (v_group_id + 1);
        end;
        v_digest := v_mix(v_digest, v_nearest);
        v_index := (v_index + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
