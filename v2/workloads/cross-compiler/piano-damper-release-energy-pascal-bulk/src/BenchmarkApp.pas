library BenchmarkApp;

{$mode objfpc}

var
  v_amplitude: array[0..87] of LongInt;
  v_target_amp: array[0..87] of LongInt;
  v_release_tick: array[0..87] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_performance, v_note, v_tick, v_attack, v_pedal, v_level, v_envelope: LongInt;
begin
  FillChar(v_amplitude, SizeOf(v_amplitude), 0);
  FillChar(v_target_amp, SizeOf(v_target_amp), 0);
  FillChar(v_release_tick, SizeOf(v_release_tick), 0);
    v_digest := 17;
    v_performance := 0;
    while (v_performance < 45) do begin
      v_note := 0;
      while (v_note < 88) do begin
        v_amplitude[v_note] := 0;
        v_release_tick[v_note] := 0;
        v_note := (v_note + 1);
      end;
      v_tick := 0;
      while (v_tick < 240) do begin
        v_attack := (((17 * v_tick) + (11 * v_performance)) mod 88);
        v_amplitude[v_attack] := (370 + (((19 * v_tick) + (17 * v_performance)) mod 600));
        v_release_tick[v_attack] := ((v_tick + 3) + (v_tick mod 17));
        v_pedal := (((v_tick div 7) + v_performance) mod 5);
        v_note := 0;
        while (v_note < 88) do begin
          v_level := v_amplitude[v_note];
          if (v_tick >= v_release_tick[v_note]) then begin
            v_level := ((v_level * (7 + v_pedal)) div 13);
          end else begin
            v_level := ((v_level * 17) div 19);
          end;
          if ((v_note >= 12) and (v_pedal >= 3)) then begin
            v_level := (v_level + (v_amplitude[(v_note - 12)] div 19));
          end;
          v_target_amp[v_note] := v_level;
          v_note := (v_note + 1);
        end;
        v_note := 0;
        v_envelope := 0;
        while (v_note < 88) do begin
          v_amplitude[v_note] := v_target_amp[v_note];
          v_envelope := (v_envelope + (v_amplitude[v_note] * (1 + (v_note mod 7))));
          v_note := (v_note + 1);
        end;
        if ((v_tick mod 6) = 5) then begin
          v_digest := v_mix(v_digest, v_envelope);
        end;
        v_tick := (v_tick + 1);
      end;
      v_performance := (v_performance + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
