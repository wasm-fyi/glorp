library TramIntervals;

{$mode objfpc}

type
  TInterval = record
    Arrives, Departs: LongInt;
  end;

const
  Timetable: array[1..8] of TInterval = (
    (Arrives: 2; Departs: 11), (Arrives: 4; Departs: 9),
    (Arrives: 9; Departs: 15), (Arrives: 10; Departs: 12),
    (Arrives: 0; Departs: 6), (Arrives: 18; Departs: 25),
    (Arrives: 12; Departs: 20), (Arrives: 20; Departs: 28)
  );

function Benchmark: LongInt; cdecl;
var
  Delta: array[0..31] of LongInt;
  Occupied, Peak, PlatformMinutes, Minute, Index: LongInt;
begin
  FillChar(Delta, SizeOf(Delta), 0);
  for Index := Low(Timetable) to High(Timetable) do
  begin
    Inc(Delta[Timetable[Index].Arrives]);
    Dec(Delta[Timetable[Index].Departs]);
  end;
  Peak := 0;
  Occupied := 0;
  PlatformMinutes := 0;
  for Minute := Low(Delta) to High(Delta) do
  begin
    Inc(Occupied, Delta[Minute]);
    if Occupied > Peak then Peak := Occupied;
    Inc(PlatformMinutes, Occupied);
  end;
  Result := Peak * 1000 + PlatformMinutes;
end;

exports Benchmark name 'benchmark';

begin
end.
