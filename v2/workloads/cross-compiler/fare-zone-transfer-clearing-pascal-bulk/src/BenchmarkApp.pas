library BenchmarkApp;

{$mode objfpc}

var
  v_last_time: array[0..1535] of LongInt;
  v_last_zone: array[0..1535] of LongInt;
  v_paid_today: array[0..1535] of LongInt;
  v_day_of_card: array[0..1535] of LongInt;
  v_operator_money: array[0..11] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_trace, v_card, v_day, v_operator, v_event, v_waived, v_minute, v_timepoint, v_region, v_zone, v_baseline, v_cap, v_fare, v_upgrade: LongInt;
begin
  FillChar(v_last_time, SizeOf(v_last_time), 0);
  FillChar(v_last_zone, SizeOf(v_last_zone), 0);
  FillChar(v_paid_today, SizeOf(v_paid_today), 0);
  FillChar(v_day_of_card, SizeOf(v_day_of_card), 0);
  FillChar(v_operator_money, SizeOf(v_operator_money), 0);
    v_digest := 17;
    v_trace := 0;
    while (v_trace < 20) do begin
      v_card := 0;
      while (v_card < 1536) do begin
        v_day_of_card[v_card] := (-1);
        v_last_time[v_card] := (-720);
        v_last_zone[v_card] := 0;
        v_paid_today[v_card] := 0;
        v_card := (v_card + 1);
      end;
      v_day := 0;
      while (v_day < 21) do begin
        v_operator := 0;
        while (v_operator < 12) do begin
          v_operator_money[v_operator] := 0;
          v_operator := (v_operator + 1);
        end;
        v_event := 0;
        v_waived := 0;
        while (v_event < 6144) do begin
          v_minute := ((v_event * 15) div 64);
          v_timepoint := ((v_day * 1440) + v_minute);
          v_region := ((((v_trace * 29) + (v_day * 7)) + (v_event div 96)) mod 37);
          v_card := ((((v_event * 109) + ((v_event div 13) * 37)) + (v_region * 41)) mod 1536);
          v_operator := ((((v_card * 19) + (v_event div 7)) + v_trace) mod 12);
          v_zone := ((((v_event div 17) + (v_operator * 3)) + (v_day * 5)) mod 8);
          v_baseline := ((140 + (53 * v_zone)) + (7 * (v_operator mod 3)));
          v_cap := (850 + (45 * (v_card mod 5)));
          if ((v_card mod 11) < 4) then begin
            v_baseline := ((v_baseline * 2) div 3);
            v_cap := ((v_cap * 2) div 3);
          end;
          if (v_day_of_card[v_card] <> v_day) then begin
            v_day_of_card[v_card] := v_day;
            v_paid_today[v_card] := 0;
          end;
          v_fare := v_baseline;
          if ((v_timepoint - v_last_time[v_card]) <= 87) then begin
            v_upgrade := (v_zone - v_last_zone[v_card]);
            v_fare := 0;
            if (v_upgrade > 0) then begin
              v_fare := (53 * v_upgrade);
            end;
            if (v_fare > v_baseline) then begin
              v_fare := v_baseline;
            end;
          end;
          if ((v_paid_today[v_card] + v_fare) > v_cap) then begin
            v_fare := (v_cap - v_paid_today[v_card]);
          end;
          v_waived := ((v_waived + v_baseline) - v_fare);
          v_operator_money[v_operator] := (v_operator_money[v_operator] + v_fare);
          v_paid_today[v_card] := (v_paid_today[v_card] + v_fare);
          v_last_time[v_card] := v_timepoint;
          v_last_zone[v_card] := v_zone;
          v_event := (v_event + 1);
        end;
        v_digest := v_mix(v_digest, v_waived);
        v_operator := 0;
        while (v_operator < 12) do begin
          v_digest := v_mix(v_digest, v_operator_money[v_operator]);
          v_operator := (v_operator + 1);
        end;
        v_day := (v_day + 1);
      end;
      v_trace := (v_trace + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
