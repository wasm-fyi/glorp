library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_remaining: array[0..383] of LongInt;
  v_due: array[0..383] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_issued: LongInt;
  v_completed: LongInt;
  v_expired: LongInt;
  v_digest: LongInt;
  v_tick: LongInt;
  generated_0: LongInt;
  v_bursts: LongInt;
  v_lane: LongInt;
  v_job: LongInt;
  v_i: LongInt;
begin
  FillChar(v_remaining, SizeOf(v_remaining), 0);
  FillChar(v_due, SizeOf(v_due), 0);
  v_issued := 0;
  v_completed := 0;
  v_expired := 0;
  v_digest := 17;
  for v_tick := 0 to (980 - 1) do begin
    if ((v_tick < 900) and ((v_tick mod 7) < 2)) then begin
      if ((v_tick mod 47) < 4) then begin
        generated_0 := 2;
      end else begin
        generated_0 := 1;
      end;
      v_bursts := generated_0;
      for v_lane := 0 to (v_bursts - 1) do begin
        v_remaining[v_issued] := (1 + (((v_tick * 13) + (v_lane * 3)) mod 7));
        v_due[v_issued] := ((v_tick + 5) + (((v_tick * 17) + (v_lane * 11)) mod 46));
        Inc(v_issued);
      end;
    end;
    v_job := (-1);
    for v_i := 0 to (v_issued - 1) do begin
      if (v_remaining[v_i] > 0) then begin
        if (v_due[v_i] < v_tick) then begin
          v_remaining[v_i] := 0;
          Inc(v_expired);
        end else begin
          if ((v_job < 0) or (v_due[v_i] < v_due[v_job])) then begin
            v_job := v_i;
          end;
        end;
      end;
    end;
    if (v_job >= 0) then begin
      Dec(v_remaining[v_job]);
      if (v_remaining[v_job] = 0) then begin
        Inc(v_completed);
        v_digest := ((((v_digest * 31) + (v_job * 13)) + v_tick) mod 16777213);
      end;
    end;
  end;
  Exit(((((v_digest * 31) + (v_completed * 17)) + (v_expired * 43)) mod 16777213));
end;

exports v_benchmark name 'benchmark';

begin
end.
