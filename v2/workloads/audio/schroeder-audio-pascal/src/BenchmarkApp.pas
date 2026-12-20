library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_long_delay: array[0..388] of LongInt;
  v_short_delay: array[0..232] of LongInt;
  v_diffusion: array[0..70] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_mix: LongInt;
  v_i: LongInt;
  v_sample: LongInt;
  v_phase: LongInt;
  v_signal: LongInt;
  v_first: LongInt;
  v_second: LongInt;
  v_third: LongInt;
  v_delayed_a: LongInt;
  v_delayed_b: LongInt;
  v_delayed_c: LongInt;
  v_comb: LongInt;
  v_wet: LongInt;
  v_digital: LongInt;
begin
  FillChar(v_long_delay, SizeOf(v_long_delay), 0);
  FillChar(v_short_delay, SizeOf(v_short_delay), 0);
  FillChar(v_diffusion, SizeOf(v_diffusion), 0);
  v_digest := 17;
  for v_mix := 0 to (19 - 1) do begin
    for v_i := 0 to (389 - 1) do begin
      v_long_delay[v_i] := 0;
    end;
    for v_i := 0 to (233 - 1) do begin
      v_short_delay[v_i] := 0;
    end;
    for v_i := 0 to (71 - 1) do begin
      v_diffusion[v_i] := 0;
    end;
    for v_sample := 0 to (4900 - 1) do begin
      v_phase := (((v_sample * (19 + v_mix)) + ((v_sample div 32) * 11)) mod 511);
      v_signal := ((v_phase - 255) * 9);
      if ((v_sample mod 317) < 3) then begin
        v_signal := (v_signal + 3390);
      end;
      v_first := (v_sample mod 389);
      v_second := (v_sample mod 233);
      v_third := (v_sample mod 71);
      v_delayed_a := v_long_delay[v_first];
      v_delayed_b := v_short_delay[v_second];
      v_delayed_c := v_diffusion[v_third];
      v_long_delay[v_first] := (v_signal + ((v_delayed_a * (23 + v_mix)) div 64));
      v_short_delay[v_second] := (v_signal + ((v_delayed_b * (37 - v_mix)) div 64));
      v_comb := ((v_delayed_a + v_delayed_b) div 2);
      v_diffusion[v_third] := (v_comb + ((v_delayed_c * 17) div 32));
      v_wet := (v_delayed_c - ((v_comb * 17) div 32));
      v_digital := (((v_signal * 3) + (v_wet * 5)) div 8);
      if ((v_sample mod 11) = 0) then begin
        v_digest := ((((v_digest * 31) + v_digital) + 16000) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
