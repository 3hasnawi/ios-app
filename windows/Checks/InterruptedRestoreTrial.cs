using System.Diagnostics;
using System.Reflection;
using System.Security.Cryptography;
using AnbarPayroll;

static class InterruptedRestoreTrial
{
    sealed class ExitOnIndexing : IProgress<string>
    {
        public void Report(string message)
        {
            if (message.Contains("فهرسة الاستقطاعات", StringComparison.Ordinal))
                Environment.Exit(86);
        }
    }

    internal static void Interrupt(string root, string archive)
    {
        new Store(root).Import(archive, new ExitOnIndexing());
        throw new InvalidOperationException("Fault injection did not run");
    }

    static string Digest(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream));
    }

    internal static void Run(string fixtures)
    {
        var temp = Directory.CreateTempSubdirectory("restore-isolation-");
        try
        {
            var store = new Store(temp.FullName);
            string original = Path.Combine(fixtures, "valid.zip");
            string next = Path.Combine(fixtures, "separate-trust.zip");
            store.Import(original);
            string? active = store.Active;
            string digest = Digest(original);
            var previousTotals = store.Summary(new());
            if (previousTotals.Count != 40 || digest == Digest(next))
                throw new Exception("Invalid trial inputs");

            void CheckOriginal()
            {
                var reopened = new Store(temp.FullName);
                if (reopened.Active != active || Digest(reopened.Archive) != digest ||
                    reopened.Summary(new()) != previousTotals || reopened.Months().Count != 4)
                    throw new Exception("Original accounting data changed");
            }

            var start = new ProcessStartInfo("dotnet") { UseShellExecute = false };
            foreach (string arg in new[] { Assembly.GetExecutingAssembly().Location, "--interrupt-restore", temp.FullName, next })
                start.ArgumentList.Add(arg);
            using (var child = Process.Start(start)!)
            {
                if (!child.WaitForExit(60000)) { child.Kill(true); throw new TimeoutException(); }
                if (child.ExitCode != 86) throw new Exception("Trial missed the interruption point");
            }
            CheckOriginal();
            foreach (var name in new[] { "damaged", "wrong-trust-count", "missing-trust" })
            {
                try { store.ApplyWorkspace(Path.Combine(fixtures, name + ".zip"), store.WorkspaceStamp); }
                catch (InvalidDataException) { CheckOriginal(); continue; }
                throw new Exception("Incomplete archive accepted: " + name);
            }

            using var verified = store.PrepareWorkspace(next, true);
            try { store.ApplyWorkspace(original, store.WorkspaceStamp, verified); }
            catch (InvalidDataException)
            {
                CheckOriginal();
                store.ApplyWorkspace(next, store.WorkspaceStamp, verified);
                var installed = new Store(temp.FullName);
                if (Digest(installed.Archive) != Digest(next) || installed.Summary(new()) != previousTotals ||
                    installed.EmployeeDetails("اسم أمانة تجريبي").Trust.Entries.Single().Amount != 4800)
                    throw new Exception("Retry did not restore all accounting fields");
                Console.WriteLine("PASS process exit during indexing, rejected damaged and incomplete archives, replacement after validation, and successful retry");
                return;
            }
            throw new Exception("Substituted archive accepted");
        }
        finally { temp.Delete(true); }
    }
}
