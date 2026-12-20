library BenchmarkApp;

{$mode objfpc}

var
  v_signal_block: array[0..4127] of LongInt;
  v_filter_tap: array[0..31] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_track, v_slot, v_distance, v_coefficient, v_i, v_phase, v_overtone, v_current, v_filtered, v_partial, v_sample, v_excess: LongInt;
begin
  FillChar(v_signal_block, SizeOf(v_signal_block), 0);
  FillChar(v_filter_tap, SizeOf(v_filter_tap), 0);
    v_digest := 17;
    v_track := 0;
    while (v_track < 30) do begin
      v_slot := 0;
      while (v_slot < 32) do begin
        v_distance := v_slot;
        if (v_slot >= 16) then begin
          v_distance := (31 - v_slot);
        end;
        v_coefficient := (v_distance * (v_distance + 1));
        if (((v_distance mod 6) < 3) and (v_distance < 12)) then begin
          v_coefficient := (0 - v_coefficient);
        end;
        v_filter_tap[v_slot] := v_coefficient;
        v_signal_block[v_slot] := 0;
        v_slot := (v_slot + 1);
      end;
      v_i := 0;
      while (v_i < 4096) do begin
        v_phase := ((v_i * (31 + (v_track mod 11))) mod 1024);
        if (v_phase >= 512) then begin
          v_phase := (1023 - v_phase);
        end;
        v_overtone := (((v_i * (47 + (v_track mod 13))) + ((v_i div 79) * 17)) mod 576);
        if (v_overtone >= 288) then begin
          v_overtone := (575 - v_overtone);
        end;
        v_signal_block[(v_i + 32)] := ((((v_phase - 256) * 31) + ((v_overtone - 144) * 13)) + (((v_i * 157) + (v_track * 13)) mod 89));
        v_i := (v_i + 1);
      end;
      v_current := 0;
      while (v_current < 4096) do begin
        v_phase := 0;
        v_filtered := 0;
        while (v_phase < 4) do begin
          v_slot := v_phase;
          v_partial := 0;
          while (v_slot < 32) do begin
            v_partial := (v_partial + (v_filter_tap[v_slot] * v_signal_block[((v_current + 32) - v_slot)]));
            v_slot := (v_slot + 4);
          end;
          v_filtered := (v_filtered + v_partial);
          v_phase := (v_phase + 1);
        end;
        v_sample := (v_filtered div 256);
        if (v_sample > 16000) then begin
          v_excess := (v_sample - 16000);
          v_sample := (16000 + (v_excess div 4));
        end else if (v_sample < (-16000)) then begin
          v_excess := (v_sample + 16000);
          v_sample := ((-16000) + (v_excess div 4));
        end;
        v_digest := v_mix(v_digest, (v_sample + 65536));
        v_current := (v_current + 4);
      end;
      v_track := (v_track + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
