library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_tempoTicks: array[0..72] of LongInt;
  v_tempoValues: array[0..72] of LongInt;
  v_eventTicks: array[0..368] of LongInt;
  v_eventVoices: array[0..368] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_sequence: LongInt;
  v_ratio: LongInt;
  v_tick: LongInt;
  v_event: LongInt;
  v_tempo: LongInt;
  v_clockTick: LongInt;
  v_micros: LongInt;
  v_fraction: LongInt;
  v_target: LongInt;
  v_boundary: LongInt;
  v_scaled: LongInt;
begin
  FillChar(v_tempoTicks, SizeOf(v_tempoTicks), 0);
  FillChar(v_tempoValues, SizeOf(v_tempoValues), 0);
  FillChar(v_eventTicks, SizeOf(v_eventTicks), 0);
  FillChar(v_eventVoices, SizeOf(v_eventVoices), 0);
  v_digest := 17;
  for v_sequence := 0 to (29 - 1) do begin
    v_tempoTicks[0] := 0;
    for v_ratio := 0 to (73 - 1) do begin
      if (v_ratio > 0) then begin
        v_tempoTicks[v_ratio] := ((v_tempoTicks[(v_ratio - 1)] + 41) + (((v_ratio * 151) + (v_sequence * 37)) mod 487));
      end;
      v_tempoValues[v_ratio] := (240000 + (((v_ratio * 6713) + (v_sequence * 11807)) mod 700000));
    end;
    v_tick := 0;
    for v_event := 0 to (369 - 1) do begin
      v_tick := (v_tick + (3 + ((((v_event * 17) + (v_sequence * 13)) + ((v_event div 21) * 31)) mod 71)));
      v_eventTicks[v_event] := v_tick;
      v_eventVoices[v_event] := (((v_event * 31) + (v_sequence * 17)) mod 163);
    end;
    v_tempo := 0;
    v_clockTick := 0;
    v_micros := 0;
    v_fraction := 0;
    for v_event := 0 to (369 - 1) do begin
      v_target := v_eventTicks[v_event];
      while (((v_tempo + 1) < 73) and (v_tempoTicks[(v_tempo + 1)] <= v_target)) do begin
        v_boundary := v_tempoTicks[(v_tempo + 1)];
        v_scaled := (((v_boundary - v_clockTick) * v_tempoValues[v_tempo]) + v_fraction);
        v_micros := (v_micros + (v_scaled div 480));
        v_fraction := (v_scaled mod 480);
        v_clockTick := v_boundary;
        Inc(v_tempo);
      end;
      v_scaled := (((v_target - v_clockTick) * v_tempoValues[v_tempo]) + v_fraction);
      v_micros := (v_micros + (v_scaled div 480));
      v_fraction := (v_scaled mod 480);
      v_clockTick := v_target;
      v_digest := ((((((v_digest * 31) + (v_micros mod 100003)) + (7 * v_eventVoices[v_event])) + (13 * v_tempo)) + v_fraction) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
