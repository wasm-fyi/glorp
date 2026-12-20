library BenchmarkApp;

{$mode objfpc}

var
  v_accepted: array[0..63] of LongInt;
  v_waits: array[0..63] of LongInt;
  v_active_staff: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_cycle, v_depot, v_minute, v_inbound, v_waiting, v_shipped: LongInt;
begin
  FillChar(v_accepted, SizeOf(v_accepted), 0);
  FillChar(v_waits, SizeOf(v_waits), 0);
  FillChar(v_active_staff, SizeOf(v_active_staff), 0);
    v_digest := 17;
    v_cycle := 0;
    while (v_cycle < 33) do begin
      v_depot := 0;
      while (v_depot < 64) do begin
        v_accepted[v_depot] := 0;
        v_waits[v_depot] := 0;
        v_active_staff[v_depot] := 0;
        v_depot := (v_depot + 1);
      end;
      v_minute := 0;
      while (v_minute < 360) do begin
        v_depot := 0;
        while (v_depot < 64) do begin
          v_inbound := ((((31 * v_depot) + (29 * v_minute)) + ((v_minute div 17) * v_cycle)) mod 91);
          v_waiting := (v_waits[v_depot] + v_inbound);
          if ((v_waiting > 81) and (v_active_staff[v_depot] < 6)) then begin
            v_active_staff[v_depot] := (v_active_staff[v_depot] + 1);
          end else if ((v_waiting < 29) and (v_active_staff[v_depot] > 0)) then begin
            v_active_staff[v_depot] := (v_active_staff[v_depot] - 1);
          end;
          v_shipped := ((14 + (v_active_staff[v_depot] * 6)) + (v_depot mod 11));
          if (v_shipped > v_waiting) then begin
            v_shipped := v_waiting;
          end;
          v_waits[v_depot] := (v_waiting - v_shipped);
          if (v_waits[v_depot] > 137) then begin
            v_waits[v_depot] := 137;
          end;
          v_accepted[v_depot] := (v_accepted[v_depot] + v_shipped);
          v_depot := (v_depot + 1);
        end;
        v_minute := (v_minute + 1);
      end;
      v_depot := 0;
      while (v_depot < 64) do begin
        v_digest := v_mix(v_digest, ((v_accepted[v_depot] + (91 * v_waits[v_depot])) + v_active_staff[v_depot]));
        v_depot := (v_depot + 1);
      end;
      v_cycle := (v_cycle + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
