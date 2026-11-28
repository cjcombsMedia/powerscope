using PowerScope.Core.Model;
using PowerScope.Core.Motion;
using PowerScope.Core.Power;

namespace PowerScope.Core.Tests;

[TestClass]
public sealed class FormatTests
{
    [TestMethod]
    public void Watts_matches_the_Mac()
    {
        Assert.AreEqual("7.1", Format.Watts(7.06));
        Assert.AreEqual("22.3", Format.Watts(-22.3));
        Assert.AreEqual("140", Format.Watts(140.4));
    }

    [TestMethod]
    public void Signed_watts_use_a_real_minus_and_no_sign_at_idle()
    {
        Assert.AreEqual("+40.1", Format.SignedWatts(40.1));
        Assert.AreEqual("−15.1", Format.SignedWatts(-15.1));
        Assert.AreEqual("0.0", Format.SignedWatts(0.03));
    }

    [TestMethod]
    public void Durations_read_as_minutes_or_hours()
    {
        Assert.AreEqual(("52", "min"), Format.Duration(52));
        Assert.AreEqual(("1:42", "h"), Format.Duration(102));
        Assert.AreEqual("1 h 42 min", Format.DurationPhrase(102));
        Assert.AreEqual("2 h", Format.DurationPhrase(120));
        Assert.AreEqual("7 min", Format.DurationPhrase(7));
    }

    [TestMethod]
    public void Volts_and_amps_drop_trailing_zeros()
    {
        Assert.AreEqual("5 V", Format.Volts(5));
        Assert.AreEqual("4.75 V", Format.Volts(4.75));
        Assert.AreEqual("1.5 A", Format.Amps(1.5));
    }
}

[TestClass]
public sealed class ChargeColorsTests
{
    [TestMethod]
    public void Levels_follow_the_thresholds()
    {
        var c = ChargeColors.Standard;
        Assert.AreEqual(ChargeLevel.High, c.Level(51));
        Assert.AreEqual(ChargeLevel.Medium, c.Level(50));
        Assert.AreEqual(ChargeLevel.Medium, c.Level(20));
        Assert.AreEqual(ChargeLevel.Low, c.Level(19));
    }

    [TestMethod]
    public void Moving_one_threshold_keeps_a_five_point_gap()
    {
        var c = ChargeColors.Standard.WithGreenAbove(25);
        Assert.AreEqual(25, c.GreenAbove);
        Assert.AreEqual(20, c.RedBelow);
        c = ChargeColors.Standard.WithRedBelow(45);
        Assert.AreEqual(50, c.GreenAbove);
        c = new ChargeColors(30, 25).WithRedBelow(28);
        Assert.AreEqual(33, c.GreenAbove);
    }
}

[TestClass]
public sealed class StateTests
{
    private static PowerSnapshot Battery(bool external, double? watts, double percent = 50, bool charging = false) => new()
    {
        HasBattery = true,
        ExternalConnected = external,
        BatteryW = watts,
        ChargePercent = percent,
        IsCharging = charging,
    };

    [TestMethod]
    public void Measured_battery_watts_decide_the_state()
    {
        Assert.AreEqual(PowerState.Charging, Battery(true, 12).State);
        Assert.AreEqual(PowerState.DrainingOnAdapter, Battery(true, -3).State);
        Assert.AreEqual(PowerState.OnBattery, Battery(false, -10).State);
        Assert.AreEqual(PowerState.Holding, Battery(true, 0, 80).State);
        Assert.AreEqual(PowerState.Full, Battery(true, 0, 100).State);
    }

    [TestMethod]
    public void No_battery_on_the_adapter_reads_as_full()
    {
        Assert.AreEqual(PowerState.Full, new PowerSnapshot { HasBattery = false, ExternalConnected = true }.State);
        Assert.AreEqual(PowerState.NoBattery, new PowerSnapshot { HasBattery = false, ExternalConnected = false }.State);
    }

    [TestMethod]
    public void Health_is_full_over_design()
    {
        var r = new PowerSnapshot { FullChargeCapacity = 69165, DesignCapacity = 90005 };
        Assert.AreEqual(76.85, r.HealthPercent!.Value, 0.01);
    }
}

[TestClass]
public sealed class BatteryRuntimeTests
{
    [TestMethod]
    public void On_battery_it_counts_down_to_five_percent()
    {
        var r = new PowerSnapshot { HasBattery = true, ExternalConnected = false, ChargePercent = 55, FullChargeCapacity = 60000, BatteryW = -15 };
        var runtime = BatteryRuntime.From(r)!;
        Assert.IsTrue(runtime.OnBattery);
        Assert.AreEqual(30, runtime.RemainingWh, 1e-9);           // 60 Wh × 50%
        Assert.AreEqual(120, runtime.MinutesToLow);
        Assert.AreEqual(40, runtime.MinutesSaved(3.75));           // 30 / 11.25 h − 2 h
    }

    [TestMethod]
    public void On_the_adapter_it_needs_the_PCs_draw()
    {
        var r = new PowerSnapshot { HasBattery = true, ExternalConnected = true, ChargePercent = 80, FullChargeCapacity = 60000, BatteryW = 0 };
        Assert.IsNull(BatteryRuntime.From(r));
        Assert.IsNotNull(BatteryRuntime.From(r with { SystemLoadW = 20 }));
    }

    [TestMethod]
    public void Tiny_and_implausible_savings_are_hidden()
    {
        var runtime = BatteryRuntime.From(new PowerSnapshot { HasBattery = true, ExternalConnected = false, ChargePercent = 55, FullChargeCapacity = 60000, BatteryW = -10 })!;
        Assert.IsNull(runtime.MinutesSaved(0.05));
        Assert.IsNull(runtime.MinutesSaved(9.5));
    }
}

[TestClass]
public sealed class PhaseTests
{
    [TestMethod]
    public void Sleep_beats_everything_then_screens_then_the_card()
    {
        Assert.AreEqual(PowerPhase.Asleep, PhasePolicy.Target(true, false, true, true));
        Assert.AreEqual(PowerPhase.Hidden, PhasePolicy.Target(false, true, true, true));
        Assert.AreEqual(PowerPhase.Hidden, PhasePolicy.Target(false, false, false, true));
        Assert.AreEqual(PowerPhase.Card, PhasePolicy.Target(false, false, true, true));
        Assert.AreEqual(PowerPhase.Tray, PhasePolicy.Target(false, false, true, false));
    }

    [TestMethod]
    public void Paused_phases_never_poll()
    {
        Assert.IsNull(PhasePolicy.PollInterval(PowerPhase.Asleep, false, 2));
        Assert.IsNull(PhasePolicy.PollInterval(PowerPhase.Hidden, false, 2));
        Assert.AreEqual(TimeSpan.FromSeconds(2), PhasePolicy.PollInterval(PowerPhase.Card, false, 2));
        Assert.AreEqual(TimeSpan.FromSeconds(5), PhasePolicy.PollInterval(PowerPhase.Card, true, 2));
        Assert.AreEqual(TimeSpan.FromSeconds(10), PhasePolicy.PollInterval(PowerPhase.Tray, false, 2));
        Assert.AreEqual(TimeSpan.FromSeconds(60), PhasePolicy.PollInterval(PowerPhase.Tray, true, 2));
        Assert.AreEqual(0, PhasePolicy.FollowUpDelays(PowerPhase.Hidden, false).Count);
    }
}

[TestClass]
public sealed class HistoryTests
{
    [TestMethod]
    public void Watts_ease_but_a_plug_change_shows_at_once()
    {
        var h = new ReadingHistory();
        var t = DateTimeOffset.Now;
        h.Ingest(new PowerSnapshot { Date = t, ExternalConnected = true, BatteryW = 10 });
        Assert.AreEqual(10, h.Reading.BatteryW);
        h.Ingest(new PowerSnapshot { Date = t.AddSeconds(2), ExternalConnected = true, BatteryW = 20 });
        Assert.AreEqual(15, h.Reading.BatteryW);
        h.Ingest(new PowerSnapshot { Date = t.AddSeconds(4), ExternalConnected = false, BatteryW = -8 });
        Assert.AreEqual(-8, h.Reading.BatteryW);
    }

    [TestMethod]
    public void History_keeps_five_minutes()
    {
        var h = new ReadingHistory();
        var t = DateTimeOffset.Now;
        for (int i = 0; i < 200; i++)
        {
            h.Ingest(new PowerSnapshot { Date = t.AddSeconds(2 * i), SystemLoadW = 10 });
        }
        Assert.IsTrue(h.Samples[^1].Date - h.Samples[0].Date <= ReadingHistory.Window);
        Assert.AreEqual(151, h.Samples.Count);
    }
}

[TestClass]
public sealed class ReaderTests
{
    private static SystemPower.SYSTEM_POWER_STATUS Status(byte ac, byte percent, int lifeTime = -1) =>
        new() { ACLineStatus = ac, BatteryFlag = 0, BatteryLifePercent = percent, BatteryLifeTime = lifeTime };

    [TestMethod]
    public void A_held_charge_reads_as_not_charging_with_no_invented_watts()
    {
        var battery = new BatteryDevice.Reading(BatteryDevice.BATTERY_POWER_ON_LINE, 55333, 69165, 90005, 0, 15738, null, null);
        var r = PowerReader.Combine(DateTimeOffset.Now, Status(1, 80), [battery], 20.7);
        Assert.AreEqual(PowerState.Holding, r.State);
        Assert.IsTrue(r.ChargeInhibited);
        Assert.IsNull(r.IncomingW);
        Assert.IsNull(r.SystemLoadW);
        Assert.AreEqual(0, r.BatteryW);
        Assert.AreEqual(20.7, r.CpuPackageW);
        Assert.AreEqual(15.738, r.BatteryVoltage);
    }

    [TestMethod]
    public void On_battery_the_PC_uses_what_the_battery_gives()
    {
        var battery = new BatteryDevice.Reading(BatteryDevice.BATTERY_DISCHARGING, 30000, 60000, 90000, -18000, 15000, 120, null);
        var r = PowerReader.Combine(DateTimeOffset.Now, Status(0, 50, 6000), [battery], null);
        Assert.AreEqual(PowerState.OnBattery, r.State);
        Assert.AreEqual(-18, r.BatteryW);
        Assert.AreEqual(18, r.SystemLoadW);
        Assert.AreEqual(0, r.IncomingW);
        Assert.AreEqual(100, r.MinutesToEmpty);
        Assert.AreEqual(120, r.CycleCount);
    }

    [TestMethod]
    public void Charging_works_out_the_time_to_full()
    {
        var battery = new BatteryDevice.Reading(BatteryDevice.BATTERY_POWER_ON_LINE | BatteryDevice.BATTERY_CHARGING, 30000, 60000, 60000, 30000, 16000, null, null);
        var r = PowerReader.Combine(DateTimeOffset.Now, Status(1, 50), [battery], null);
        Assert.AreEqual(PowerState.Charging, r.State);
        Assert.AreEqual(60, r.MinutesToFull);
    }

    [TestMethod]
    public void A_desktop_has_no_battery()
    {
        var r = PowerReader.Combine(DateTimeOffset.Now, Status(1, 255), [], 35);
        Assert.IsFalse(r.HasBattery);
        Assert.AreEqual(PowerState.Full, r.State);
    }

    [TestMethod]
    public void This_PC_can_be_read_without_errors()
    {
        var r = PowerReader.Read();
        Assert.AreNotEqual(DateTimeOffset.MinValue, r.Date);
        PowerReader.ReleaseHardware();
    }
}

[TestClass]
public sealed class MotionTests
{
    [TestMethod]
    public void Easing_curves_start_and_end_at_rest()
    {
        foreach (var c in new[] { Curves.EaseInOut, Curves.EaseOut, Curves.EaseIn })
        {
            Assert.AreEqual(0, c.Ease(0), 1e-9);
            Assert.AreEqual(1, c.Ease(1), 1e-9);
        }
        Assert.AreEqual(0.5, Curves.EaseInOut.Ease(0.5), 1e-3);
    }

    [TestMethod]
    public void The_gauge_spring_overshoots_a_little_and_settles()
    {
        var s = Spring.SwiftUI(0.9, 0.15);
        double peak = Enumerable.Range(0, 300).Max(i => s.Value(i / 100.0));
        Assert.IsTrue(peak is > 1.0 and < 1.1, $"peak {peak}");
        Assert.AreEqual(1, s.Value(s.SettlingDuration), 0.002);
    }

    [TestMethod]
    public void The_genie_ends_inside_the_icon_both_ways_up()
    {
        var panel = new RectD(100, 0, 404, 800);
        // The card stands above the icon; its far edge is the top of the card, 10 points into the window.
        var up = new GenieGeometry(panel, 10, 300, 1000, 22, 1100, targetBelow: true);
        var start = up.Frame(0, 10, 0);
        Assert.AreEqual(100, start.X, 1e-6);
        Assert.AreEqual(404, start.Width, 1e-6);
        Assert.AreEqual(0, start.Y, 1e-6);
        var end = up.Frame(0, 10, 1);
        Assert.AreEqual(22, end.Width, 0.1);
        Assert.AreEqual(1000, end.Bottom, 12);

        var down = new GenieGeometry(new RectD(100, 100, 404, 800), 870, 300, 20, 22, 1100, targetBelow: false);
        var last = down.Frame(860, 870, 1);
        Assert.AreEqual(20, last.Top, 1e-6);
    }
}

[TestClass]
public sealed class CardAnchorTests
{
    private static readonly RectD Work = new(0, 0, 1920, 1080);
    private const double W = 340, H = 420;

    [TestMethod]
    public void Item_at_the_top_opens_the_card_below_it()
    {
        var p = CardAnchor.Place(new RectD(1500, 0, 90, 30), Work, W, H);
        Assert.AreEqual(CardSide.Below, p.Side);
        Assert.AreEqual(30 + CardAnchor.Gap, p.Y);
        Assert.AreEqual(1545 - W / 2, p.X);
    }

    [TestMethod]
    public void Item_at_the_bottom_opens_the_card_above_it()
    {
        var p = CardAnchor.Place(new RectD(900, 1040, 90, 30), Work, W, H);
        Assert.AreEqual(CardSide.Above, p.Side);
        Assert.AreEqual(1040 - CardAnchor.Gap - H, p.Y);
    }

    [TestMethod]
    public void Item_halfway_down_an_edge_opens_the_card_beside_it_toward_the_middle()
    {
        var left = CardAnchor.Place(new RectD(0, 500, 90, 30), Work, W, H);
        Assert.AreEqual(CardSide.Right, left.Side);
        Assert.AreEqual(90 + CardAnchor.Gap, left.X);
        Assert.AreEqual(515 - H / 2, left.Y);

        var right = CardAnchor.Place(new RectD(1830, 500, 90, 30), Work, W, H);
        Assert.AreEqual(CardSide.Left, right.Side);
        Assert.AreEqual(1830 - CardAnchor.Gap - W, right.X);
    }

    [TestMethod]
    public void Card_stays_inside_the_work_area_in_a_corner()
    {
        var p = CardAnchor.Place(new RectD(1860, 0, 60, 30), Work, W, H);
        Assert.AreEqual(CardSide.Below, p.Side);
        Assert.AreEqual(1920 - CardAnchor.Margin - W, p.X);
    }

    [TestMethod]
    public void Short_screen_with_no_room_above_or_below_uses_the_roomier_side()
    {
        var shortWork = new RectD(0, 0, 1920, 500);
        var p = CardAnchor.Place(new RectD(300, 230, 90, 30), shortWork, W, H);
        Assert.AreEqual(CardSide.Right, p.Side);
        Assert.IsTrue(p.Y >= CardAnchor.Margin && p.Y + H <= 500 - CardAnchor.Margin + 0.001);
    }

    [TestMethod]
    public void Anchor_text_reads_four_whole_numbers()
    {
        Assert.AreEqual((1546, 1, 120, 33), CardAnchor.Parse("1546,1,120,33"));
        Assert.IsNull(CardAnchor.Parse("1546,1,120"));
        Assert.IsNull(CardAnchor.Parse("a,b,c,d"));
        Assert.IsNull(CardAnchor.Parse("0,0,0,10"));
        Assert.IsNull(CardAnchor.Parse(null));
    }
}
