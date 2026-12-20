library BenchmarkApp;

{$mode objfpc}

var
  v_district_energy: array[0..71] of LongInt;
  v_district_revenue: array[0..71] of LongInt;
  v_service_class: array[0..71] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_billing_day, v_district, v_session, v_delivered, v_hour, v_tariff: LongInt;
begin
  FillChar(v_district_energy, SizeOf(v_district_energy), 0);
  FillChar(v_district_revenue, SizeOf(v_district_revenue), 0);
  FillChar(v_service_class, SizeOf(v_service_class), 0);
    v_digest := 17;
    v_billing_day := 0;
    while (v_billing_day < 24) do begin
      v_district := 0;
      while (v_district < 72) do begin
        v_district_energy[v_district] := 0;
        v_district_revenue[v_district] := 0;
        v_service_class[v_district] := 0;
        v_district := (v_district + 1);
      end;
      v_session := 0;
      while (v_session < 4096) do begin
        v_district := ((((v_session * 97) + ((v_session div 19) * 43)) + (v_billing_day * 31)) mod 72);
        v_delivered := (40 + ((((v_session * 97) + ((v_session div 7) * 137)) + (v_billing_day * 41)) mod 931));
        v_hour := (((v_session * 19) + (v_billing_day * 17)) mod 24);
        v_tariff := (17 + (v_district mod 9));
        if ((v_hour >= 16) and (v_hour < 21)) then begin
          v_tariff := (v_tariff + 11);
        end;
        if (((v_session + (v_billing_day * 7)) mod 37) = 0) then begin
          v_district_revenue[v_district] := (v_district_revenue[v_district] - (v_delivered * v_tariff));
          v_district_energy[v_district] := (v_district_energy[v_district] - v_delivered);
        end else begin
          v_district_revenue[v_district] := (v_district_revenue[v_district] + (v_delivered * v_tariff));
          v_district_energy[v_district] := (v_district_energy[v_district] + v_delivered);
          v_service_class[v_district] := (v_service_class[v_district] + 1);
        end;
        v_session := (v_session + 1);
      end;
      v_district := 0;
      while (v_district < 72) do begin
        v_digest := v_mix(v_digest, (v_district_energy[v_district] + 1000000));
        v_digest := v_mix(v_digest, (v_district_revenue[v_district] + 3000000));
        v_digest := v_mix(v_digest, v_service_class[v_district]);
        v_district := (v_district + 1);
      end;
      v_billing_day := (v_billing_day + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
