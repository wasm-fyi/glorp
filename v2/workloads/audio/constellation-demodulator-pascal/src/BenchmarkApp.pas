library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_real_part: array[0..1751] of LongInt;
  v_imag_part: array[0..1751] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_burst: LongInt;
  v_baseline_i: LongInt;
  v_baseline_q: LongInt;
  v_i: LongInt;
  v_symbol: LongInt;
  generated_0: LongInt;
  v_expected_i: LongInt;
  generated_1: LongInt;
  v_expected_q: LongInt;
  v_offset_i: LongInt;
  v_offset_q: LongInt;
  v_mean_i: LongInt;
  v_mean_q: LongInt;
  v_pilot: LongInt;
  v_measured_i: LongInt;
  v_measured_q: LongInt;
  v_best: LongInt;
  v_label: LongInt;
  v_dx: LongInt;
  v_dy: LongInt;
  v_distance: LongInt;
begin
  FillChar(v_real_part, SizeOf(v_real_part), 0);
  FillChar(v_imag_part, SizeOf(v_imag_part), 0);
  v_digest := 17;
  for v_burst := 0 to (47 - 1) do begin
    v_baseline_i := (((v_burst * 13) mod 31) - 15);
    v_baseline_q := (((v_burst * 17) mod 29) - 14);
    for v_i := 0 to (1752 - 1) do begin
      v_symbol := ((((v_i * 57) + ((v_i div 19) * 37)) + (v_burst * 31)) mod 16);
      if (v_i < 32) then begin
        generated_0 := (-54);
      end else begin
        generated_0 := ((36 * (v_symbol mod 4)) - 54);
      end;
      v_expected_i := generated_0;
      if (v_i < 32) then begin
        generated_1 := 54;
      end else begin
        generated_1 := ((36 * (v_symbol div 4)) - 54);
      end;
      v_expected_q := generated_1;
      v_offset_i := (((((v_i * 13) + (v_burst * 17)) + ((v_i div 11) * 3)) mod 29) - 14);
      v_offset_q := (((((v_i * 7) + (v_burst * 19)) + ((v_i div 31) * 3)) mod 27) - 13);
      v_real_part[v_i] := ((v_expected_i + v_baseline_i) + v_offset_i);
      v_imag_part[v_i] := ((v_expected_q + v_baseline_q) + v_offset_q);
    end;
    v_mean_i := 0;
    v_mean_q := 0;
    for v_pilot := 0 to (32 - 1) do begin
      v_mean_i := (v_mean_i + (v_real_part[v_pilot] + 54));
      v_mean_q := (v_mean_q + (v_imag_part[v_pilot] - 54));
    end;
    v_mean_i := (v_mean_i div 32);
    v_mean_q := (v_mean_q div 32);
    for v_i := 32 to (1752 - 1) do begin
      v_measured_i := (v_real_part[v_i] - v_mean_i);
      v_measured_q := (v_imag_part[v_i] - v_mean_q);
      v_best := 99999;
      v_label := 0;
      for v_symbol := 0 to (16 - 1) do begin
        v_dx := (v_measured_i - ((36 * (v_symbol mod 4)) - 54));
        v_dy := (v_measured_q - ((36 * (v_symbol div 4)) - 54));
        v_distance := ((v_dx * v_dx) + (v_dy * v_dy));
        if (v_distance < v_best) then begin
          v_best := v_distance;
          v_label := v_symbol;
        end;
      end;
      v_digest := ((((v_digest * 31) + (v_label * 7)) + (v_best mod 101)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
