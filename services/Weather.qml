pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import QtPositioning

import qs.modules.common

Singleton {
    id: root

    // 10 minute
    readonly property bool enabled: Config.ready && (
        (Config.options?.bar?.weather?.enable ?? false)
        || (Config.options?.background?.widgets?.weather?.enable ?? false)
    )
    readonly property int fetchInterval: Config.options.bar.weather.fetchInterval * 60 * 1000
    readonly property string city: Config.options.bar.weather.city
    readonly property bool useUSCS: Config.options.bar.weather.useUSCS
    property bool gpsActive: Config.options.bar.weather.enableGPS
    property bool loaded: false
    property bool _fetching: false
    property int _retryAttempt: 0
    readonly property bool _sleeping: (SleepTransition.isDimmed ?? false) || (SleepTransition.awaitingResume ?? false)
    readonly property bool loadingActive: root.enabled && !root.loaded && (
        root._fetching
        || retryTimer.running
        || gpsFallbackTimer.running
        || (root.gpsActive && positionSource.active && (Network.wifi || Network.ethernet))
    )

    onEnabledChanged: {
        if (!root.enabled) return
        if (!root.gpsActive || root.location.valid) root.getData()
    }
    onUseUSCSChanged: if (root.enabled && (!root.gpsActive || root.location.valid)) root.getData()
    onCityChanged: if (root.enabled && root.city.trim() !== "") root.getData(true)

    function _scheduleRetry() {
        if (!root.enabled || root.loaded || root._sleeping || (!Network.wifi && !Network.ethernet)) return
        const delays = [5000, 15000, 30000, 60000]
        if (root._retryAttempt >= delays.length) return
        retryTimer.interval = delays[root._retryAttempt]
        root._retryAttempt++
        retryTimer.restart()
    }

    property var location: ({
        valid: false,
        lat: 0,
        lon: 0
    })

    property var data: ({
        uv: 0,
        humidity: 0,
        sunrise: 0,
        sunset: 0,
        windDir: 0,
        wCode: 0,
        city: "",
        wind: "",
        precip: "",
        visib: "",
        press: "",
        temp: "",
        tempFeelsLike: "",
        lastRefresh: ""
    })

    function refineData(data) {
        let temp = {}
        const rainMm = data?.rain?.["1h"] || data?.rain?.["3h"] || 0
        const snowMm = data?.snow?.["1h"] || data?.snow?.["3h"] || 0

        temp.description = data?.weather?.[0]?.description || ""
        temp.cr = data?.clouds?.all !== undefined
            ? Math.round(data.clouds.all * 0.8) + "%"
            : "0%"
        temp.humidity = (data?.main?.humidity || 0) + "%"

        const fmt = (unix) => new Date(unix * 1000).toLocaleTimeString("en-US", {
            hour: "numeric",
            minute: "2-digit",
            second: "2-digit",
            hour12: true
        })

        temp.sunrise = data?.sys?.sunrise ? fmt(data.sys.sunrise) : "0"
        temp.sunset  = data?.sys?.sunset  ? fmt(data.sys.sunset)  : "0"

        temp.windDir = data?.wind?.deg || 0
        temp.wCode = data?.weather?.[0]?.id || 0
        temp.city = data?.name || "City"

        if (root.useUSCS) {
            temp.wind = (data?.wind?.speed || 0) + " mph"
            temp.precip = ((rainMm + snowMm) * 0.0394).toFixed(2) + " in"
            temp.visib = ((data?.visibility || 0) / 1609).toFixed(1) + " mi"
            temp.press = (data?.main?.pressure || 0) + " hPa"
            temp.temp = Math.round(data?.main?.temp || 0) + "°F"
            temp.tempFeelsLike = Math.round(data?.main?.feels_like || 0) + "°F"
        } else {
            temp.wind = (data?.wind?.speed || 0) + " m/s"
            temp.precip = (rainMm + snowMm).toFixed(1) + " mm"
            temp.visib = ((data?.visibility || 0) / 1000).toFixed(1) + " km"
            temp.press = (data?.main?.pressure || 0) + " hPa"
            let roundedTemp = Math.round(data?.main?.temp || 0)
            let roundedFeels = Math.round(data?.main?.feels_like || 0)

            temp.temp = roundedTemp + "°C"
            temp.tempFeelsLike = roundedFeels + "°C"
        }

        temp.lastRefresh = DateTime.time + " • " + DateTime.date

        root.data = temp
        root.loaded = true
        root._retryAttempt = 0
        retryTimer.stop()
        gpsFallbackTimer.stop()
    }

    function getData(allowCityFallback = false) {
        if (!root.enabled || root._sleeping || root._fetching) return
        const canUseGps = root.gpsActive && root.location.valid
        const hasCity = root.city.trim() !== ""
        if (!canUseGps && !(hasCity && (!root.gpsActive || allowCityFallback))) return
        const defaultApiKey = "8b05d62206f459e1d298cbe5844d7d87"
        let apiKey = KeyringStorage.keyringData?.apiKeys?.openweather || defaultApiKey

        if (!apiKey || apiKey === "") {
            console.error("[WeatherService] Missing OpenWeather API key.")
            return
        }

        let units = root.useUSCS ? "imperial" : "metric"
        let url = "https://api.openweathermap.org/data/2.5/weather?"

        if (canUseGps) {
            url += `lat=${root.location.lat}&lon=${root.location.lon}`
        } else {
            url += `q=${encodeURIComponent(root.city.trim())}`
        }

        url += `&units=${units}`
        url += `&appid=${apiKey}`

        root._fetching = true
        const xhr = new XMLHttpRequest()
        xhr.timeout = 10000
        xhr.ontimeout = function() {
            root._fetching = false
            root._scheduleRetry()
        }
        xhr.onerror = function() {
            root._fetching = false
            root._scheduleRetry()
        }
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            root._fetching = false
            if (xhr.status !== 200 || !xhr.responseText || xhr.responseText.length === 0) {
                root._scheduleRetry()
                return
            }
            try {
                const parsedData = JSON.parse(xhr.responseText)
                if (parsedData.cod && parsedData.cod !== 200) {
                    console.error("[WeatherService] API error:", parsedData.message)
                    root._scheduleRetry()
                    return
                }
                root.refineData(parsedData)
            } catch (e) {
                console.error("[WeatherService] JSON parse error:", e.message)
                root._scheduleRetry()
            }
        }
        xhr.open("GET", url)
        xhr.send()
    }

    function formatCityName(cityName) {
        return cityName.trim().split(/\s+/).join('+')
    }

    Component.onCompleted: {
        if (!root.enabled || !root.gpsActive) return
        console.info("[WeatherService] GPS service active.")
    }

    PositionSource {
        id: positionSource
        active: root.enabled && root.gpsActive && !root._sleeping
        updateInterval: root.fetchInterval

        onPositionChanged: {
            if (position.latitudeValid && position.longitudeValid) {
                root.location.lat = position.coordinate.latitude
                root.location.lon = position.coordinate.longitude
                root.location.valid = true
                root.getData()
            } else {
                root.gpsActive = root.location.valid ? true : false
                console.error("[WeatherService] Failed to get GPS location.")
            }
        }

        onValidityChanged: {
            if (!positionSource.valid) {
                positionSource.stop()
                root.location.valid = false
                root.gpsActive = false
                console.error("[WeatherService] Could not acquire valid GPS backend.")
            }
        }
    }

    Timer {
        id: retryTimer
        interval: 5000
        repeat: false
        onTriggered: root.getData(true)
    }

    Timer {
        id: gpsFallbackTimer
        interval: 6000
        repeat: false
        running: root.enabled && root.gpsActive && !root.location.valid && !root.loaded && root.city.trim() !== "" && !root._sleeping && (Network.wifi || Network.ethernet)
        onTriggered: root.getData(true)
    }

    Connections {
        target: Network
        function onWifiChanged() {
            if (Network.wifi && root.enabled && !root.loaded) {
                root._retryAttempt = 0
                root.getData(true)
            }
        }
        function onEthernetChanged() {
            if (Network.ethernet && root.enabled && !root.loaded) {
                root._retryAttempt = 0
                root.getData(true)
            }
        }
    }

    Timer {
        running: root.enabled && (!root.gpsActive || !root.location.valid) && !root._sleeping
        repeat: true
        interval: root.fetchInterval
        triggeredOnStart: root.enabled && !root.gpsActive
        onTriggered: root.getData(true)
    }
}