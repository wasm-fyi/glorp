library BenchmarkApp;

{$mode objfpc}

var
  v_calibration: array[0..63] of LongInt;
  v_filtered: array[0..63] of LongInt;
  v_state_at: array[0..63] of LongInt;
  v_persistence: array[0..63] of LongInt;
  v_faults: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_installation, v_station, v_t, v_phase, v_signal, v_smoothed, v_state, v_goal_state, v_center, v_timer: LongInt;
begin
  FillChar(v_calibration, SizeOf(v_calibration), 0);
  FillChar(v_filtered, SizeOf(v_filtered), 0);
  FillChar(v_state_at, SizeOf(v_state_at), 0);
  FillChar(v_persistence, SizeOf(v_persistence), 0);
  FillChar(v_faults, SizeOf(v_faults), 0);
    v_digest := 17;
    v_installation := 0;
    while (v_installation < 28) do begin
      v_station := 0;
      while (v_station < 64) do begin
        v_calibration[v_station] := (100 + (((v_station * 97) + (v_installation * 71)) mod 281));
        v_filtered[v_station] := v_calibration[v_station];
        v_state_at[v_station] := 0;
        v_persistence[v_station] := 0;
        v_faults[v_station] := 0;
        v_station := (v_station + 1);
      end;
      v_t := 0;
      while (v_t < 768) do begin
        v_station := 0;
        while (v_station < 64) do begin
          v_phase := ((((v_t * 17) + (v_station * 31)) + (v_installation * 71)) mod 157);
          v_signal := ((v_calibration[v_station] + ((((v_t * 71) + ((v_t div 27) * 19)) + (v_station * 31)) mod 67)) - 31);
          if (v_phase > 91) then begin
            v_signal := ((v_signal + 81) + (((v_phase * 13) + (v_station * 17)) mod 61));
          end;
          if (((((v_station * 47) + (v_installation * 37)) + (v_t * 31)) mod 87) < 3) then begin
            v_faults[v_station] := (v_faults[v_station] + 1);
          end else begin
            v_smoothed := (((v_filtered[v_station] * 3) + v_signal) div 4);
            v_filtered[v_station] := v_smoothed;
            v_state := v_state_at[v_station];
            v_goal_state := v_state;
            v_center := v_calibration[v_station];
            if ((v_state = 0) and (v_smoothed >= (v_center + 62))) then begin
              v_goal_state := 1;
            end else if ((v_state = 1) and (v_smoothed >= (v_center + 94))) then begin
              v_goal_state := 2;
            end else if ((v_state = 2) and (v_smoothed < (v_center + 75))) then begin
              v_goal_state := 1;
            end else if ((v_state = 1) and (v_smoothed < (v_center + 45))) then begin
              v_goal_state := 0;
            end;
            if (v_state <> v_goal_state) then begin
              v_timer := (v_persistence[v_station] + 1);
              v_persistence[v_station] := v_timer;
              if (v_timer >= (2 + (v_station mod 5))) then begin
                v_state_at[v_station] := v_goal_state;
                v_persistence[v_station] := 0;
                v_digest := v_mix(v_digest, (((192 * v_t) + (3 * v_station)) + v_goal_state));
              end;
            end else begin
              v_persistence[v_station] := 0;
            end;
          end;
          v_station := (v_station + 1);
        end;
        v_t := (v_t + 1);
      end;
      v_station := 0;
      while (v_station < 64) do begin
        v_digest := v_mix(v_digest, v_faults[v_station]);
        v_digest := v_mix(v_digest, v_filtered[v_station]);
        v_station := (v_station + 1);
      end;
      v_installation := (v_installation + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
