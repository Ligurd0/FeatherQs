pragma Singleton
pragma ComponentBehavior: Bound
import qs
import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * A nice wrapper for date and time strings.
 */
Singleton {
    id: root

    readonly property string _timeFormat: Config.options?.time?.format ?? "hh:mm"
    readonly property string _shortDateFormat: Config.options?.time?.shortDateFormat ?? "dd/MM"
    readonly property string _dateFormat: Config.options?.time?.dateWithYearFormat ?? "dd/MM/yyyy"
    readonly property string _longDateFormat: Config.options?.time?.dateFormat ?? "dddd, dd/MM"
    readonly property bool _formatHasSeconds: /s/i.test(root._timeFormat)
    readonly property string _desktopClockStyle: GlobalStates.screenLocked
        ? (Config.options?.background?.widgets?.clock?.styleLocked ?? "digital")
        : (Config.options?.background?.widgets?.clock?.style ?? "digital")
    readonly property bool needsSeconds: (Config.options?.bar?.clock?.showSeconds ?? false)
        || root._formatHasSeconds
        || ((Config.options?.time?.secondPrecision ?? false)
            && (Config.options?.background?.widgets?.clock?.enable ?? false)
            && root._desktopClockStyle === "cookie")
        || (GlobalStates.settingsOpen && (Config.options?.time?.secondPrecision ?? false))

    property var clock: SystemClock {
        id: clock
        precision: root.needsSeconds ? SystemClock.Seconds : SystemClock.Minutes
        onMinutesChanged: root.syncDateTime()
        onSecondsChanged: {
            if (root._formatHasSeconds || (Config.options?.bar?.clock?.showSeconds ?? false) || (GlobalStates.settingsOpen && (Config.options?.time?.secondPrecision ?? false))) {
                root.syncTimeOnly();
            }
        }
    }

    property string time: ""
    property string timeWithSeconds: ""
    property string shortDate: ""
    property string date: ""
    property string longDate: ""
    property string collapsedCalendarFormat: ""
    readonly property bool use12HourFormat: root._timeFormat.toLowerCase().indexOf("ap") !== -1
    property int hour24: 0
    readonly property int hour12: (hour24 % 12 === 0) ? 12 : hour24 % 12
    property string hourStr: "00"
    property string minuteStr: "00"
    readonly property string digitH0: hourStr.charAt(0)
    readonly property string digitH1: hourStr.charAt(1)
    readonly property string digitM0: minuteStr.charAt(0)
    readonly property string digitM1: minuteStr.charAt(1)
    property int uptimeSeconds: 0
    property string uptime: "0h, 0m"
    property bool uptimeLoaded: false

    readonly property bool uptimeVisible: GlobalStates.sidebarRightOpen
        || GlobalStates.settingsOpen
        || (Config.options?.background?.widgets?.userCard?.enable ?? false)

    function syncTimeOnly() {
        const d = clock.date;
        const loc = Qt.locale();
        const fmt = root._timeFormat;
        root.time = loc.toString(d, fmt);
        if (/s/i.test(fmt)) root.timeWithSeconds = root.time;
        else if (fmt.includes("mm")) root.timeWithSeconds = loc.toString(d, fmt.replace("mm", "mm:ss"));
        else root.timeWithSeconds = loc.toString(d, fmt + ":ss");
    }

    function syncDateTime() {
        const d = clock.date;
        const loc = Qt.locale();
        root.syncTimeOnly();
        root.shortDate = loc.toString(d, root._shortDateFormat);
        root.date = loc.toString(d, root._dateFormat);
        root.longDate = loc.toString(d, root._longDateFormat);
        root.collapsedCalendarFormat = loc.toString(d, "dddd, MMMM dd");
        root.hour24 = d.getHours();
        root.hourStr = (root.use12HourFormat ? root.hour12 : root.hour24).toString().padStart(2, "0");
        root.minuteStr = loc.toString(d, "mm");
    }

    function refreshUptime() {
        fileUptime.reload();
    }

    on_TimeFormatChanged: root.syncDateTime()
    on_ShortDateFormatChanged: root.syncDateTime()
    on_DateFormatChanged: root.syncDateTime()
    on_LongDateFormatChanged: root.syncDateTime()
    onUptimeVisibleChanged: {
        if (root.uptimeVisible) root.refreshUptime();
    }
    Component.onCompleted: {
        root.syncDateTime();
        root.refreshUptime();
    }

    Timer {
        interval: 60000
        running: root.uptimeVisible
        repeat: true
        onTriggered: root.refreshUptime()
    }

    FileView {
        id: fileUptime
        path: "/proc/uptime"
        printErrors: false
        onLoaded: {
            const textUptime = fileUptime.text();
            const uptimeSeconds = Number(textUptime.split(" ")[0] ?? 0);
            root.uptimeSeconds = Math.floor(uptimeSeconds);

            const days = Math.floor(uptimeSeconds / 86400);
            const hours = Math.floor((uptimeSeconds % 86400) / 3600);
            const minutes = Math.floor((uptimeSeconds % 3600) / 60);

            let formatted = "";
            if (days > 0)
                formatted += `${days}d`;
            if (hours > 0)
                formatted += `${formatted ? ", " : ""}${hours}h`;
            if (minutes > 0 || !formatted)
                formatted += `${formatted ? ", " : ""}${minutes}m`;
            root.uptime = formatted;
            root.uptimeLoaded = true;
        }
        onLoadFailed: {
            root.uptimeLoaded = true;
        }
    }
}