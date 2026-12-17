import QtQuick
import Quickshell
import Quickshell.Io

Panel {
  id: root
  name: "weather"
  panelWidth: Math.max(240, Panels.reach - gap)
  modal: false

  property var hours: []
  property double fetched: 0
  property string place: ""
  readonly property int span: 24

  function hourLabel(stamp) {
    var h = Number(stamp.slice(11, 13))
    return (h % 12 === 0 ? 12 : h % 12) + (h < 12 ? "a" : "p")
  }

  function load() {
    if (place === "" || fetch.running) return
    if (Date.now() - fetched < 10 * 60 * 1000) return
    var at = place.trim().split(/\s+/)
    if (at.length < 2) return
    fetch.command = ["curl", "-fsS", "--max-time", "10",
      "https://api.open-meteo.com/v1/forecast?latitude=" + Number(at[0]).toFixed(1) + "&longitude=" + Number(at[1]).toFixed(1) +
      "&hourly=temperature_2m,precipitation_probability,dew_point_2m" +
      "&temperature_unit=fahrenheit&timezone=auto&forecast_days=3"]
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
        var t = h.temperature_2m
        var end = Math.min(h.time.length, first + root.span + 1)
        var lo = Math.min.apply(null, t.slice(first, end)), hi = Math.max.apply(null, t.slice(first, end))
        while (end < h.time.length && (t[end] < lo || t[end] > hi)) {
          lo = Math.min(lo, t[end])
          hi = Math.max(hi, t[end])
          end++
        }
        var list = []
        for (var i = first; i < end; i++)
          list.push({ time: h.time[i], temp: h.temperature_2m[i], rain: h.precipitation_probability[i], dew: h.dew_point_2m[i] })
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
      var most = 0, least = 0
      for (i = 1; i < list.length; i++) {
        if (list[i].temp > list[most].temp) most = i
        if (list[i].temp < list[least].temp) least = i
      }
      ctx.fillText(root.hourLabel(list[most].time), Math.min(width - 14, Math.max(14, x(most))), height - 2)
      ctx.fillText(root.hourLabel(list[least].time), Math.min(width - 14, Math.max(14, x(least))), height - 2)
      ctx.fillStyle = String(Theme.barText)
      ctx.fillText(Math.round(list[most].temp) + "°", Math.min(width - 14, Math.max(14, x(most))), y(list[most].temp) - 4)
      ctx.fillText(Math.round(list[least].temp) + "°", Math.min(width - 14, Math.max(14, x(least))), Math.min(bottom + 12, y(list[least].temp) + 13))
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
