library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_values: array[0..1154] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_track: LongInt;
  v_sample: LongInt;
  v_period: LongInt;
  generated_0: LongInt;
  v_triangle: LongInt;
  generated_1: LongInt;
  v_spike: LongInt;
  v_anchor: LongInt;
  v_bucket: LongInt;
  v_start: LongInt;
  v_next_bucket: LongInt;
  v_mean_x: LongInt;
  v_mean_y: LongInt;
  v_samples: LongInt;
  v_i: LongInt;
  v_best: LongInt;
  v_best_area: LongInt;
  v_signed_area: LongInt;
  generated_2: LongInt;
  v_area: LongInt;
begin
  FillChar(v_values, SizeOf(v_values), 0);
  v_digest := 17;
  for v_track := 0 to (41 - 1) do begin
    for v_sample := 0 to (1155 - 1) do begin
      v_period := ((v_sample + (v_track * 7)) mod 89);
      if (v_period < 44) then begin
        generated_0 := v_period;
      end else begin
        generated_0 := (88 - v_period);
      end;
      v_triangle := generated_0;
      if ((v_sample mod 79) = v_track) then begin
        generated_1 := 800;
      end else begin
        generated_1 := 0;
      end;
      v_spike := generated_1;
      v_values[v_sample] := (((v_triangle * 23) + ((((v_sample div 61) * 7) + v_track) mod 29)) + v_spike);
    end;
    v_anchor := 0;
    for v_bucket := 0 to (64 - 1) do begin
      v_start := (1 + (v_bucket * 18));
      v_next_bucket := (v_start + 18);
      v_mean_x := 0;
      v_mean_y := 0;
      v_samples := 0;
      for v_i := v_next_bucket to ((v_next_bucket + 18) - 1) do begin
        if (v_i < 1155) then begin
          v_mean_x := (v_mean_x + v_i);
          v_mean_y := (v_mean_y + v_values[v_i]);
          Inc(v_samples);
        end;
      end;
      v_best := v_start;
      v_best_area := (-1);
      for v_i := v_start to (v_next_bucket - 1) do begin
        v_signed_area := (((v_i - v_anchor) * (v_mean_y - (v_samples * v_values[v_anchor]))) - ((v_values[v_i] - v_values[v_anchor]) * (v_mean_x - (v_samples * v_anchor))));
        if (v_signed_area < 0) then begin
          generated_2 := (-v_signed_area);
        end else begin
          generated_2 := v_signed_area;
        end;
        v_area := generated_2;
        if (v_area > v_best_area) then begin
          v_best := v_i;
          v_best_area := v_area;
        end;
      end;
      v_digest := ((((v_digest * 31) + (v_best * 7)) + v_values[v_best]) mod 16777213);
      v_anchor := v_best;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
