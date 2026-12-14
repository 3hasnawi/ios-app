using System.Runtime.InteropServices;

// A helper may briefly outlive the Swift process. Keep its workspace busy even
// after an abrupt parent exit. Open before reading the first request.
static class WorkspaceLease
{
    [DllImport("libc", EntryPoint = "flock", SetLastError = true)]
    static extern int Lock(int fd, int operation);

    public static FileStream? Acquire(string directory)
    {
        if (!OperatingSystem.IsMacOS() ||
            !Path.GetFileName(directory).StartsWith("Mahasibi-work-v1-", StringComparison.Ordinal))
            return null;

        var path = Path.Combine(directory, ".owner-v1");
        var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        const int shared = 1, nonBlocking = 4;
        if (Lock(stream.SafeFileHandle.DangerousGetHandle().ToInt32(), shared | nonBlocking) == 0 &&
            File.Exists(path))
            return stream;

        stream.Dispose();
        throw new IOException("Workspace unavailable.");
    }
}
