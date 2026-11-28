using System.Reflection;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using PowerScope.Card;
using PowerScope.Shell;

namespace PowerScope;

/// <summary>
/// The tray app: a battery in the notification area that pours the card out when clicked. No window in
/// the taskbar, no network calls, no analytics, no third-party code.
/// </summary>
public partial class App : Application
{
    private readonly string[] _args;
    private AppSettings _settings = null!;
    private PowerMonitor _monitor = null!;
    private TrayIcon _tray = null!;
    private TrayRenderer _trayRenderer = null!;
    private CardWindow _card = null!;
    private PanelController _panel = null!;
    private PowerCoordinator _power = null!;
    private string? _loginError;
    private bool _explorerRestartPending;
    private string? _taskbarError;
    private static readonly string Version =
        typeof(App).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion.Split('+')[0] ?? "";

    private const uint CmdToggle = 1, CmdSettings = 2, CmdLogin = 3, CmdQuit = 4;

    internal App(string[] args)
    {
        _args = args;
        InitializeComponent();
        // The card closing doesn't end the app; only Quit does.
        DispatcherShutdownMode = DispatcherShutdownMode.OnExplicitShutdown;
        UnhandledException += (_, e) => Log.Write($"unhandled: {e.Exception}");
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var queue = DispatcherQueue.GetForCurrentThread();
        _settings = AppSettings.Load();
        _monitor = new PowerMonitor(_settings, queue);
        _tray = new TrayIcon();
        _trayRenderer = new TrayRenderer(_tray);
        _card = new CardWindow(Inputs);
        _card.SetTheme(!TrayRenderer.LightApps);
        _panel = new PanelController(_card, Inputs, _tray.IconRect, () => _settings.Animation);
        _power = new PowerCoordinator(_monitor, queue, paused => _trayRenderer.Paused = paused, reason => _panel.CloseNow(reason));

        _panel.VisibilityChanged += (shown, reason) => _power.CardVisibilityChanged(shown, reason);
        _tray.Clicked += slow =>
        {
            _power.UserIsHere();
            if (!_panel.IsShown)
            {
                _panel.Anchor = null;   // from the tray icon: open beside it
            }
            _panel.Toggle(slow);
        };
        _tray.RightClicked += () =>
        {
            _power.UserIsHere();
            ShowMenu();
        };
        _tray.OpenRequested += anchor =>
        {
            _power.UserIsHere();
            _panel.Anchor = anchor;
            _panel.Show();
        };
        _tray.QuitRequested += () => queue.TryEnqueue(Quit);
        _tray.SystemEventReceived += e =>
        {
            if (e == SystemEvent.AppearanceChanged)
            {
                _card.SetTheme(!TrayRenderer.LightApps);
                _trayRenderer.Refresh();
            }
            _power.Handle(e);
        };

        _monitor.Changed += () =>
        {
            _trayRenderer.Render(_monitor.Reading, _settings.Colors, _settings.ShowPercentage, force: false);
            _card.Invalidate();
            _panel.ContentChanged();
        };
        _monitor.Energy.Changed += () =>
        {
            _card.Invalidate();
            _panel.ContentChanged();
        };
        _settings.Changed += () =>
        {
            _trayRenderer.Render(_monitor.Reading, _settings.Colors, _settings.ShowPercentage, force: false);
            _card.Invalidate();
            _panel.ContentChanged();
        };
        _card.Clicked += OnCardClick;
        _card.SliderMoved += (key, value) =>
        {
            _settings.Colors = key == "green" ? _settings.Colors.WithGreenAbove(value) : _settings.Colors.WithRedBelow(value);
        };
        _card.EnterPressed += () =>
        {
            if (_panel.ShowSettings)
            {
                _panel.ShowSettings = false;
                _card.Invalidate();
            }
        };

        _power.Start();
        // Draw the icon as soon as the first reading lands; until then an empty battery.
        _trayRenderer.Render(_monitor.Reading, _settings.Colors, _settings.ShowPercentage, force: true);
        Log.Write($"{CardScene.BrandName} {Version} started");

        if (_args.Contains("--open"))
        {
            _panel.Anchor = Program.AnchorFrom(_args);
            GenieAnimator.After(0.5, () => _panel.Show());
        }
    }

    private CardInputs Inputs() => new()
    {
        Reading = _monitor.Reading,
        History = _monitor.History,
        SampleCount = _monitor.SampleCount,
        PollInterval = _settings.PollInterval,
        Colors = _settings.Colors,
        ShowPercentage = _settings.ShowPercentage,
        Animation = _settings.Animation,
        LaunchAtLogin = _settings.LaunchesAtLogin,
        HideWindowsBattery = AppSettings.HidesWindowsBattery,
        ExplorerRestartPending = _explorerRestartPending,
        TaskbarError = _taskbarError,
        LoginError = _loginError,
        TopApps = _monitor.Energy.Top,
        AppsWatts = _monitor.Energy.TotalWatts,
        ShowSettings = _panel?.ShowSettings ?? false,
        Revealed = _panel?.Revealed ?? true,
        Version = Version,
        Now = DateTimeOffset.Now,
    };

    private void OnCardClick(Hit hit)
    {
        switch (hit.Id)
        {
            case "gear":
                _panel.ShowSettings = true;
                break;
            case "done":
                _panel.ShowSettings = false;
                break;
            case "poll":
                _settings.PollInterval = CardScene.PollChoices[(int)hit.Value];
                break;
            case "animation":
                _settings.Animation = hit.Value == 0 ? AnimationStyle.Genie : AnimationStyle.Spring;
                break;
            case "show-percentage":
                _settings.ShowPercentage = hit.Value == 1;
                break;
            case "launch-at-login":
                _loginError = _settings.SetLaunchAtLogin(hit.Value == 1);
                break;
            case "hide-windows-battery":
                _taskbarError = _settings.SetHideWindowsBattery(hit.Value == 1);
                _explorerRestartPending = _taskbarError is null;
                break;
            case "restart-explorer":
                _explorerRestartPending = false;
                _panel.Hide();
                Task.Run(AppSettings.RestartExplorer);
                return;
            case "reset-colors":
                _settings.Colors = Core.Model.ChargeColors.Standard;
                break;
            case "quit":
                Quit();
                return;
        }
        _card.Invalidate();
        _panel.ContentChanged();
    }

    private void ShowMenu()
    {
        uint command = _tray.ShowMenu(
        [
            (CmdToggle, _panel.IsShown ? $"Hide {CardScene.BrandName}" : $"Open {CardScene.BrandName}", false, true),
            (CmdSettings, "Settings…", false, false),
            (0, null, false, false),
            (CmdLogin, "Launch at Sign-in", _settings.LaunchesAtLogin, false),
            (0, null, false, false),
            (CmdQuit, $"Quit {CardScene.BrandName}", false, false),
        ]);
        switch (command)
        {
            case CmdToggle:
                _panel.Toggle();
                break;
            case CmdSettings:
                _panel.Show(settingsPage: true);
                break;
            case CmdLogin:
                _loginError = _settings.SetLaunchAtLogin(!_settings.LaunchesAtLogin);
                break;
            case CmdQuit:
                Quit();
                break;
        }
    }

    private void Quit()
    {
        Log.Write("quit");
        _panel.CloseNow("quit");
        _trayRenderer.Dispose();
        _tray.Dispose();
        SingleInstance.Release();
        Exit();
    }
}
