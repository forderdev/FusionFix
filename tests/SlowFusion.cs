using System;
using System.IO;
using System.Threading;

// Stand-in for Fusion.exe in the launch tests. Fusion runs for several seconds
// and then restarts the game, so the thing worth measuring is whether the Lua
// script returns immediately or sits waiting on the child's pipe.
internal static class SlowFusion
{
    private static int Main(string[] args)
    {
        string directory = AppDomain.CurrentDomain.BaseDirectory;
        File.WriteAllText(Path.Combine(directory, "SlowFusion.started"),
            DateTime.UtcNow.ToString("o") + Environment.NewLine + string.Join("\n", args));
        Console.WriteLine("SlowFusion running");
        Console.Out.Flush();
        Thread.Sleep(5000);
        File.WriteAllText(Path.Combine(directory, "SlowFusion.finished"),
            DateTime.UtcNow.ToString("o"));
        return 0;
    }
}
