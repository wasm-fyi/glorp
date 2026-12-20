library BenchmarkApp;

{$mode objfpc}

var
  v_previous_cost: array[0..7] of LongInt;
  v_step_cost: array[0..7] of LongInt;
  v_backtrace: array[0..12287] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_session, v_state, v_tick, v_hidden, v_observed, v_emission, v_choice, v_best, v_prior, v_change, v_cost, v_best_state: LongInt;
begin
  FillChar(v_previous_cost, SizeOf(v_previous_cost), 0);
  FillChar(v_step_cost, SizeOf(v_step_cost), 0);
  FillChar(v_backtrace, SizeOf(v_backtrace), 0);
    v_digest := 17;
    v_session := 0;
    while (v_session < 16) do begin
      v_state := 0;
      while (v_state < 8) do begin
        v_previous_cost[v_state] := (((v_state + v_session) mod 8) * 17);
        v_state := (v_state + 1);
      end;
      v_tick := 0;
      while (v_tick < 1536) do begin
        v_hidden := ((((v_tick div 21) + v_session) + ((v_tick div 93) * 5)) mod 8);
        v_observed := ((((v_hidden * 13) + 5) + (((v_tick * 19) + (v_session * 7)) mod 11)) mod 37);
        if ((v_tick mod 19) < 3) then begin
          v_observed := (((v_tick * 31) + (v_session * 13)) mod 37);
        end;
        v_state := 0;
        while (v_state < 8) do begin
          v_emission := (v_observed - (((v_state * 13) + 10) mod 37));
          v_choice := 0;
          v_best := 10000000;
          v_prior := 0;
          while (v_prior < 8) do begin
            v_change := (((8 + v_state) - v_prior) mod 8);
            v_cost := ((v_previous_cost[v_prior] + (v_change * v_change)) + 3);
            if (v_change = 7) then begin
              v_cost := (v_previous_cost[v_prior] + 6);
            end;
            if (v_cost < v_best) then begin
              v_best := v_cost;
              v_choice := v_prior;
            end;
            v_prior := (v_prior + 1);
          end;
          v_step_cost[v_state] := (v_best + (v_emission * v_emission));
          v_backtrace[((v_tick * 8) + v_state)] := v_choice;
          v_state := (v_state + 1);
        end;
        v_state := 0;
        while (v_state < 8) do begin
          v_previous_cost[v_state] := v_step_cost[v_state];
          v_state := (v_state + 1);
        end;
        v_tick := (v_tick + 1);
      end;
      v_best_state := 0;
      v_state := 1;
      while (v_state < 8) do begin
        if (v_previous_cost[v_state] < v_previous_cost[v_best_state]) then begin
          v_best_state := v_state;
        end;
        v_state := (v_state + 1);
      end;
      v_digest := v_mix(v_digest, v_previous_cost[v_best_state]);
      while (v_tick > 0) do begin
        v_tick := (v_tick - 1);
        v_digest := v_mix(v_digest, v_best_state);
        v_best_state := v_backtrace[((v_tick * 8) + v_best_state)];
      end;
      v_session := (v_session + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
