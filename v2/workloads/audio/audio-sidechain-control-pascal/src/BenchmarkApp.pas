library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_input: array[0..2047] of LongInt;
  v_control: array[0..2047] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_take: LongInt;
  v_i: LongInt;
  v_signal: LongInt;
  v_envelope: LongInt;
  v_gain: LongInt;
  generated_0: LongInt;
  v_weight: LongInt;
  v_threshold: LongInt;
  v_desired: LongInt;
  generated_1: LongInt;
  v_balance: LongInt;
  v_sample: LongInt;
begin
  FillChar(v_input, SizeOf(v_input), 0);
  FillChar(v_control, SizeOf(v_control), 0);
  v_digest := 17;
  for v_take := 0 to (47 - 1) do begin
    for v_i := 0 to (2048 - 1) do begin
      v_signal := ((((v_i * 17) + (v_take * 31)) + ((v_i div 51) * 5)) mod 511);
      v_input[v_i] := ((v_signal - 255) * 47);
      v_control[v_i] := ((((v_i * 51) + (v_take * 11)) + ((v_i div 37) * 29)) mod 20001);
    end;
    v_envelope := 0;
    v_gain := 4096;
    for v_i := 0 to (2048 - 1) do begin
      if (v_control[v_i] > v_envelope) then begin
        generated_0 := 5;
      end else begin
        generated_0 := 71;
      end;
      v_weight := generated_0;
      v_envelope := (((v_envelope * v_weight) + (v_control[v_i] * (72 - v_weight))) div 72);
      v_threshold := (2400 + ((v_take * 71) mod 2900));
      v_desired := 4096;
      if (v_envelope > v_threshold) then begin
        v_desired := (((v_threshold + ((v_envelope - v_threshold) div 4)) * 4096) div v_envelope);
      end;
      if (v_desired < v_gain) then begin
        generated_1 := 2;
      end else begin
        generated_1 := 15;
      end;
      v_balance := generated_1;
      v_gain := (((v_gain * v_balance) + (v_desired * (16 - v_balance))) div 16);
      v_sample := ((v_input[v_i] * v_gain) div 4096);
      v_digest := (((((v_digest * 31) + v_sample) + 16000) + (v_envelope mod 111)) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
