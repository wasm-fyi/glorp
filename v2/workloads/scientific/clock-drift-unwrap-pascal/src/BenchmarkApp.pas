library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_phase: array[0..8] of LongInt;
  v_times: array[0..8] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_node: LongInt;
  v_epoch: LongInt;
  v_elapsed: LongInt;
  v_offset: LongInt;
  v_jitter: LongInt;
  v_reported: LongInt;
  v_last: LongInt;
  v_expected_ticks: LongInt;
  v_prediction: LongInt;
  v_delta: LongInt;
  v_current: LongInt;
  v_signal: LongInt;
begin
  FillChar(v_phase, SizeOf(v_phase), 0);
  FillChar(v_times, SizeOf(v_times), 0);
  v_digest := 17;
  for v_node := 0 to (9 - 1) do begin
    v_phase[v_node] := (4030 + (4 * v_node));
    v_times[v_node] := 0;
  end;
  for v_epoch := 1 to (733 - 1) do begin
    v_elapsed := (v_epoch * 83);
    for v_node := 0 to (9 - 1) do begin
      if ((((v_epoch * 7) + (v_node * 3)) mod 29) < 4) then begin
        Continue;
      end;
      v_offset := ((4030 + (v_node * 4)) + ((v_elapsed * (997 + (2 * v_node))) div 1000));
      v_jitter := ((((v_epoch * 13) + (v_node * 7)) mod 9) - 4);
      v_reported := ((v_offset + v_jitter) mod 4096);
      v_last := v_phase[v_node];
      v_expected_ticks := (v_elapsed - v_times[v_node]);
      v_prediction := (v_last + v_expected_ticks);
      v_delta := ((((v_reported - (v_prediction mod 4096)) + 6144) mod 4096) - 2048);
      v_current := (v_prediction + v_delta);
      v_phase[v_node] := v_current;
      v_times[v_node] := v_elapsed;
      v_signal := ((((v_current - v_last) * 17) + (37 * v_delta)) + 911);
      v_digest := ((((v_digest * 31) + v_signal) + v_node) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
