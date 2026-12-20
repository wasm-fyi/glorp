using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private record struct Sample(int Inflow, int Required, int Capacity);

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile()
    {
        var events = new Dictionary<string, Sample[]>
        {
            ["North"] = new Sample[] { new(125, 71, 100), new(23, 91, 100), new(54, 29, 100) },
            ["West"] = new Sample[] { new(57, 62, 60), new(80, 24, 60), new(19, 39, 60) },
            ["Depot"] = new Sample[] { new(29, 31, 35), new(68, 20, 35), new(14, 43, 35) },
        };
        int discharge = 0;
        int shortages = 0;
        foreach (var station in events.Values)
        {
            int storage = 0;
            foreach (var sample in station)
            {
                int available = storage + sample.Inflow;
                int delivered = Math.Min(available, sample.Required);
                shortages += sample.Required - delivered;
                int remainder = available - delivered;
                storage = Math.Min(sample.Capacity, remainder);
                discharge += remainder - storage;
            }
        }
        return shortages * 1000 + discharge;
    }

    public static int Main()
    {
        return Reconcile();
    }
}
