using System.Globalization;

namespace PowerScope.Shell;

/// <summary>
/// The pause/resume log, the Windows counterpart of the Mac's os.Logger lines: one line per pause, resume
/// or problem, in %LOCALAPPDATA%\CJ's PowerScope\power.log. Written only when something changes, so it
/// costs nothing at idle; it's trimmed to its last half when it passes 256 KB.
/// </summary>
internal static class Log
{
    private static readonly Lock s_lock = new();
    private const long MaxBytes = 256 * 1024;

    public static string FilePath { get; } = Path.Combine(AppPaths.DataFolder, "power.log");

    public static void Write(string message)
    {
        string line = string.Create(CultureInfo.InvariantCulture, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}  {message}{Environment.NewLine}");
        lock (s_lock)
        {
            try
            {
                Directory.CreateDirectory(AppPaths.DataFolder);
                var info = new FileInfo(FilePath);
                if (info.Exists && info.Length > MaxBytes)
                {
                    string text = File.ReadAllText(FilePath);
                    File.WriteAllText(FilePath, text[(text.Length / 2)..]);
                }
                File.AppendAllText(FilePath, line);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                System.Diagnostics.Debug.WriteLine(line);
            }
        }
    }
}

internal static class AppPaths
{
    public const string Name = "CJ's PowerScope";
    public static string DataFolder { get; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Name);
}
