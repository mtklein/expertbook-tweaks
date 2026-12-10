import QtQuick
import Quickshell
import Quickshell.Io

Panel {
  id: root
  name: "weather"
  panelWidth: 400
  modal: false

  property var hours: []
  property double fetched: 0
  property string place: ""
  readonly property int step: 2
  readonly property int rows: 9
  readonly property int span: 24

  function glyph(code, day) {
    if (code >= 95) return "󰖓"
    if ((code >= 71 && code <= 77) || code === 85 || code === 86) return "󰖘"
    if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) return "󰖗"
    if (code === 45 || code === 48) return "󰖑"
    if (code === 3) return "󰖐"
    if (code === 2) return day ? "󰖕" : "󰼱"
    return day ? "󰖨" : "󰖔"
  }

  function hourLabel(stamp) {
    var h = Number(stamp.slice(11, 13))
    return (h % 12 === 0 ? 12 : h % 12) + (h < 12 ? " AM" : " PM")
  }

  function load() {
    if (place === "" || fetch.running) return
    if (Date.now() - fetched < 10 * 60 * 1000) return
    var at = place.trim().split(/\s+/)
    if (at.length < 2) return
    fetch.command = ["curl", "-fsS", "--max-time", "10",
      "https://api.open-meteo.com/v1/forecast?latitude=" + Number(at[0]).toFixed(1) + "&longitude=" + Number(at[1]).toFixed(1) +
      "&hourly=temperature_2m,precipitation_probability,dew_point_2m,weather_code,wind_speed_10m,is_day" +
      "&temperature_unit=fahrenheit&wind_speed_unit=mph&timezone=auto&forecast_days=3"]
    fetch.running = true
  }

  onOpenChanged: if (open) load()

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/sky-place"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      root.place = text()
      root.fetched = 0
      if (root.open) root.load()
    }
  }

  Process {
    id: fetch
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(String(text)) } catch (e) { return }
        var h = data.hourly
        if (!h || !h.time) return
        var now = Qt.formatDateTime(new Date(), "yyyy-MM-ddTHH:00")
        var first = h.time.indexOf(now)
        if (first < 0) return
        var list = []
        for (var i = first; i < Math.min(h.time.length, first + root.span + 1); i++)
          list.push({ time: h.time[i], temp: h.temperature_2m[i], rain: h.precipitation_probability[i],
                      dew: h.dew_point_2m[i], code: h.weather_code[i], wind: h.wind_speed_10m[i], day: h.is_day[i] === 1 })
        root.hours = list
        root.fetched = Date.now()
      }
    }
  }

  Canvas {
    id: chart
    width: parent.width
    height: 84
    visible: root.hours.length > 1
    property var hours: root.hours
    onHoursChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var list = hours
      if (list.length < 2) return
      var top = 14, bottom = height - 16
      var lo = 1e9, hi = -1e9
      for (var i = 0; i < list.length; i++) {
        lo = Math.min(lo, list[i].temp, list[i].dew)
        hi = Math.max(hi, list[i].temp, list[i].dew)
      }
      if (hi - lo < 10) { var mid = (hi + lo) / 2; lo = mid - 5; hi = mid + 5 }
      var x = function(i) { return 4 + i * (width - 8) / (list.length - 1) }
      var y = function(v) { return bottom - (v - lo) / (hi - lo) * (bottom - top) }
      var slot = (width - 8) / (list.length - 1)
      ctx.fillStyle = Qt.rgba(0.42, 0.66, 1, 0.35)
      for (i = 0; i < list.length; i++) {
        var p = list[i].rain || 0
        if (p > 0) ctx.fillRect(x(i) - slot / 2 + 1, bottom - p / 100 * (bottom - top), slot - 2, p / 100 * (bottom - top))
      }
      ctx.lineWidth = 1.5
      ctx.strokeStyle = String(Theme.dimText)
      ctx.beginPath()
      for (i = 0; i < list.length; i++) i === 0 ? ctx.moveTo(x(i), y(list[i].dew)) : ctx.lineTo(x(i), y(list[i].dew))
      ctx.stroke()
      ctx.lineWidth = 2
      ctx.strokeStyle = String(Theme.barText)
      ctx.beginPath()
      for (i = 0; i < list.length; i++) i === 0 ? ctx.moveTo(x(i), y(list[i].temp)) : ctx.lineTo(x(i), y(list[i].temp))
      ctx.stroke()
      ctx.font = "11px '" + Theme.textFont + "'"
      ctx.fillStyle = String(Theme.dimText)
      ctx.textAlign = "center"
      for (i = 0; i < list.length; i += 6) ctx.fillText(root.hourLabel(list[i].time), Math.min(width - 22, Math.max(22, x(i))), height - 2)
      var most = 0, least = 0
      for (i = 1; i < list.length; i++) {
        if (list[i].temp > list[most].temp) most = i
        if (list[i].temp < list[least].temp) least = i
      }
      ctx.fillStyle = String(Theme.barText)
      ctx.fillText(Math.round(list[most].temp) + "°", Math.min(width - 14, Math.max(14, x(most))), y(list[most].temp) - 4)
      ctx.fillText(Math.round(list[least].temp) + "°", Math.min(width - 14, Math.max(14, x(least))), Math.min(bottom + 12, y(list[least].temp) + 13))
    }
  }

  Row {
    visible: root.hours.length > 1
    height: 18
    spacing: 14
    Row {
      spacing: 4
      Rectangle { width: 12; height: 2; color: Theme.barText; anchors.verticalCenter: parent.verticalCenter }
      BarText { text: "Temperature"; color: Theme.dimText; font.pixelSize: 11; height: 18 }
    }
    Row {
      spacing: 4
      Rectangle { width: 12; height: 2; color: Theme.dimText; anchors.verticalCenter: parent.verticalCenter }
      BarText { text: "Dew point"; color: Theme.dimText; font.pixelSize: 11; height: 18 }
    }
    Row {
      spacing: 4
      Rectangle { width: 10; height: 10; color: Qt.rgba(0.42, 0.66, 1, 0.35); anchors.verticalCenter: parent.verticalCenter }
      BarText { text: "Chance of rain"; color: Theme.dimText; font.pixelSize: 11; height: 18 }
    }
  }

  Item { width: 1; height: 6; visible: root.hours.length > 1 }

  Row {
    visible: root.hours.length > 1
    height: 20
    Item { width: 58 + Theme.slot; height: 1 }
    Repeater {
      model: ["Temp", "Rain", "Dew pt", "Wind"]
      BarText {
        required property string modelData
        width: 66
        height: 20
        horizontalAlignment: Text.AlignRight
        text: modelData
        color: Theme.dimText
        font.pixelSize: 11
      }
    }
  }

  Repeater {
    model: {
      var picked = []
      for (var i = 0; i < root.hours.length && picked.length < root.rows; i += root.step) picked.push(root.hours[i])
      return picked
    }
    Row {
      required property var modelData
      height: 24
      BarText { width: 58; height: 24; text: root.hourLabel(modelData.time) }
      BarIcon { height: 24; text: root.glyph(modelData.code, modelData.day) }
      BarText { width: 66; height: 24; horizontalAlignment: Text.AlignRight; text: Math.round(modelData.temp) + "°" }
      BarText { width: 66; height: 24; horizontalAlignment: Text.AlignRight; text: Math.round(modelData.rain) + "%"; color: modelData.rain >= 30 ? Theme.selected : Theme.barText }
      BarText { width: 66; height: 24; horizontalAlignment: Text.AlignRight; text: Math.round(modelData.dew) + "°" }
      BarText { width: 66; height: 24; horizontalAlignment: Text.AlignRight; text: Math.round(modelData.wind) + " mph" }
    }
  }

  BarText {
    visible: root.hours.length < 2
    width: parent.width
    height: Theme.rowHeight
    text: fetch.running ? "Loading the forecast…" : "No forecast"
    color: Theme.dimText
  }
}
