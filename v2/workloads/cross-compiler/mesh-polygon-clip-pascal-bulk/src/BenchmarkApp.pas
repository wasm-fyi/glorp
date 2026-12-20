library BenchmarkApp;

{$mode objfpc}

var
  v_x_points: array[0..11] of LongInt;
  v_y_points: array[0..11] of LongInt;
  v_next_x: array[0..11] of LongInt;
  v_next_y: array[0..11] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_tile, v_triangle, v_i, v_count, v_boundary, v_clips, v_axis, v_cutoff, v_direction, v_prior, v_a, v_b, v_av, v_bv, v_low, v_high, v_other, v_signed_area, v_next_point: LongInt;
begin
  FillChar(v_x_points, SizeOf(v_x_points), 0);
  FillChar(v_y_points, SizeOf(v_y_points), 0);
  FillChar(v_next_x, SizeOf(v_next_x), 0);
  FillChar(v_next_y, SizeOf(v_next_y), 0);
    v_digest := 17;
    v_tile := 0;
    while (v_tile < 28) do begin
      v_triangle := 0;
      while (v_triangle < 576) do begin
        v_i := 0;
        while (v_i < 3) do begin
          v_x_points[v_i] := (((((v_triangle * 173) + (((v_triangle div 17) * v_i) * 31)) + (v_tile * 13)) + (v_i * 137)) mod 384);
          v_y_points[v_i] := (((((v_triangle * 131) + (((v_triangle div 19) * v_i) * 17)) + (v_tile * 43)) + (v_i * 163)) mod 384);
          v_i := (v_i + 1);
        end;
        v_count := 3;
        v_boundary := 0;
        while ((v_boundary < 4) and (v_count > 0)) do begin
          v_clips := 0;
          v_axis := (v_boundary mod 2);
          v_cutoff := 64;
          v_direction := 1;
          if (v_boundary > 1) then begin
            v_cutoff := 320;
            v_direction := (-1);
          end;
          v_i := 0;
          while (v_i < v_count) do begin
            v_prior := (((v_i + v_count) - 1) mod v_count);
            v_a := v_x_points[v_prior];
            v_b := v_x_points[v_i];
            v_av := v_y_points[v_prior];
            v_bv := v_y_points[v_i];
            if (v_axis = 1) then begin
              v_a := v_y_points[v_prior];
              v_b := v_y_points[v_i];
              v_av := v_x_points[v_prior];
              v_bv := v_x_points[v_i];
            end;
            v_low := ((v_a - v_cutoff) * v_direction);
            v_high := ((v_b - v_cutoff) * v_direction);
            if (((v_low < 0) and (v_high >= 0)) or ((v_low >= 0) and (v_high < 0))) then begin
              v_other := (v_av + (((v_bv - v_av) * (v_cutoff - v_a)) div (v_b - v_a)));
              if (v_axis = 0) then begin
                v_next_x[v_clips] := v_cutoff;
                v_next_y[v_clips] := v_other;
              end else begin
                v_next_x[v_clips] := v_other;
                v_next_y[v_clips] := v_cutoff;
              end;
              v_clips := (v_clips + 1);
            end;
            if (v_high >= 0) then begin
              v_next_x[v_clips] := v_x_points[v_i];
              v_next_y[v_clips] := v_y_points[v_i];
              v_clips := (v_clips + 1);
            end;
            v_i := (v_i + 1);
          end;
          v_i := 0;
          while (v_i < v_clips) do begin
            v_x_points[v_i] := v_next_x[v_i];
            v_y_points[v_i] := v_next_y[v_i];
            v_i := (v_i + 1);
          end;
          v_count := v_clips;
          v_boundary := (v_boundary + 1);
        end;
        v_signed_area := 0;
        v_i := 0;
        while (v_i < v_count) do begin
          v_next_point := ((v_i + 1) mod v_count);
          v_signed_area := ((v_signed_area + (v_x_points[v_i] * v_y_points[v_next_point])) - (v_x_points[v_next_point] * v_y_points[v_i]));
          v_i := (v_i + 1);
        end;
        if (v_signed_area < 0) then begin
          v_signed_area := (0 - v_signed_area);
        end;
        v_digest := v_mix(v_digest, v_count);
        v_digest := v_mix(v_digest, v_signed_area);
        v_triangle := (v_triangle + 1);
      end;
      v_tile := (v_tile + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
