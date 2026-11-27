using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32;
using PowerScope.Card;
using PowerScope.Core.Model;

namespace PowerScope.Shell;

/// <summary>
/// The Mac app's settings: refresh interval, charge-color thresholds, the percentage on the icon and the
/// pop-out animation, kept in %LOCALAPPDATA%\CJ's PowerScope\settings.json. Launch at sign-in lives in the
/// per-user Run key, which Windows owns (Task Manager's Startup apps page can turn it off too).
/// </summary>
internal sealed class AppSettings
{
    private static readonly string FilePath = Path.Combine(AppPaths.DataFolder, "settings.json");

    private Stored _stored;

    private AppSettings(Stored stored) => _stored = stored;

    /// <summary>Raised after any change.</summary>
    public event Action? Changed;

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var stored = JsonSerializer.Deserialize(File.ReadAllText(FilePath), SettingsJson.Default.Stored);
                if (stored is not null)
                {
                    return new AppSettings(stored.Validated());
                }
            }
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        {
            Log.Write($"settings unreadable, using defaults: {ex.Message}");
        }
        return new AppSettings(new Stored());
    }

    public double PollInterval
    {
        get => _stored.PollInterval;
        set => Update(_stored with { PollInterval = CardScene.PollChoices.Contains(value) ? value : 2 });
    }

    public ChargeColors Colors
    {
        get => new(_stored.GreenAbove, _stored.RedBelow);
        set => Update(_stored with { GreenAbove = value.GreenAbove, RedBelow = value.RedBelow });
    }

    public bool ShowPercentage
    {
        get => _stored.ShowPercentage;
        set => Update(_stored with { ShowPercentage = value });
    }

    public AnimationStyle Animation
    {
        get => _stored.Animation == "spring" ? AnimationStyle.Spring : AnimationStyle.Genie;
        set => Update(_stored with { Animation = value == AnimationStyle.Spring ? "spring" : "genie" });
    }

    private void Update(Stored next)
    {
        if (next == _stored)
        {
            return;
        }
        _stored = next;
        Save();
        Changed?.Invoke();
    }

    private void Save()
    {
        try
        {
            Directory.CreateDirectory(AppPaths.DataFolder);
            string temp = FilePath + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(_stored, SettingsJson.Default.Stored));
            File.Move(temp, FilePath, overwrite: true);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Log.Write($"settings not saved: {ex.Message}");
        }
    }

    // Launch at sign-in

    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public bool LaunchesAtLogin
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue(AppPaths.Name) is string;
        }
    }

    /// <summary>Returns an error message if Windows refused.</summary>
    public string? SetLaunchAtLogin(bool enabled)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (enabled && Environment.ProcessPath is { } exe)
            {
                key.SetValue(AppPaths.Name, $"\"{exe}\"");
            }
            else
            {
                key.DeleteValue(AppPaths.Name, throwOnMissingValue: false);
            }
            Changed?.Invoke();
            return null;
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            return ex.Message;
        }
    }

    // Hiding Windows' own battery icon: the documented per-user policy "Remove the battery meter"
    // (User Configuration > Administrative Templates > Start Menu and Taskbar), HideSCAPower = 1.
    // Windows reads it when Explorer starts.

    private const string ExplorerPolicies = @"Software\Microsoft\Windows\CurrentVersion\Policies\Explorer";

    public static bool HidesWindowsBattery
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(ExplorerPolicies);
            return key?.GetValue("HideSCAPower") is int v && v == 1;
        }
    }

    /// <summary>Returns an error message if Windows refused.</summary>
    public string? SetHideWindowsBattery(bool hide)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(ExplorerPolicies);
            if (hide)
            {
                key.SetValue("HideSCAPower", 1, RegistryValueKind.DWord);
            }
            else
            {
                key.DeleteValue("HideSCAPower", throwOnMissingValue: false);
            }
            Log.Write($"Windows battery icon {(hide ? "hidden" : "shown")} (HideSCAPower); applies when Explorer restarts");
            Changed?.Invoke();
            return null;
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            return ex.Message;
        }
    }

    /// <summary>Restarts Windows Explorer (the taskbar and desktop) so the battery icon setting takes effect.</summary>
    public static void RestartExplorer()
    {
        Log.Write("restarting Explorer for the battery icon setting");
        foreach (var p in System.Diagnostics.Process.GetProcessesByName("explorer"))
        {
            try
            {
                p.Kill();
                p.WaitForExit(5000);
            }
            catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
            {
                // already gone
            }
            finally
            {
                p.Dispose();
            }
        }
        // Windows usually restarts the shell by itself; start it if it hasn't.
        Thread.Sleep(1500);
        if (System.Diagnostics.Process.GetProcessesByName("explorer").Length == 0)
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe") { UseShellExecute = true });
        }
    }

    internal sealed record Stored
    {
        public double PollInterval { get; init; } = 2;
        public double GreenAbove { get; init; } = 50;
        public double RedBelow { get; init; } = 20;
        public bool ShowPercentage { get; init; } = true;
        public string Animation { get; init; } = "genie";

        public Stored Validated()
        {
            var colors = ChargeColors.Standard.WithGreenAbove(GreenAbove).WithRedBelow(RedBelow);
            return this with
            {
                PollInterval = CardScene.PollChoices.Contains(PollInterval) ? PollInterval : 2,
                GreenAbove = colors.GreenAbove,
                RedBelow = colors.RedBelow,
            };
        }
    }
}

[JsonSourceGenerationOptions(WriteIndented = true, PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(AppSettings.Stored))]
internal sealed partial class SettingsJson : JsonSerializerContext;
