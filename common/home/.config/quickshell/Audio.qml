import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire

Scope {
  id: root
  required property var osd
  readonly property var screenSink: {
    var monitor = Hyprland.focusedMonitor
    if (!monitor || /^eDP/.test(monitor.name)) return null
    var wanted = String((monitor.lastIpcObject || {}).model || "").toLowerCase().split(/[^a-z0-9]+/).filter(function(w) { return w !== "" })
    if (wanted.length === 0) return null
    var nodes = Pipewire.nodes.values
    for (var i = 0; i < nodes.length; i++) {
      var node = nodes[i]
      if (!node.isSink || node.isStream || !node.audio) continue
      var have = (String(node.description || "") + " " + String(node.nickname || "")).toLowerCase().split(/[^a-z0-9]+/)
      if (wanted.every(function(w) { return have.indexOf(w) >= 0 })) return node
    }
    return null
  }
  readonly property var sink: screenSink || Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource

  function report() {
    if (!sink || !sink.audio) return
    var percent = Math.round(sink.audio.volume * 100)
    osd.show(sink.audio.muted ? "muted" : "volume", percent, percent + "%")
  }

  function step(amount) {
    if (!sink || !sink.audio) return
    sink.audio.muted = false
    sink.audio.volume = Math.max(0, Math.min(1, Math.round((sink.audio.volume + amount) * 20) / 20))
    report()
  }

  PwObjectTracker {
    objects: [root.sink, root.source]
  }

  GlobalShortcut {
    appid: "shell"
    name: "volume-up"
    description: "Volume up"
    onPressed: root.step(0.05)
  }

  GlobalShortcut {
    appid: "shell"
    name: "volume-down"
    description: "Volume down"
    onPressed: root.step(-0.05)
  }

  GlobalShortcut {
    appid: "shell"
    name: "mute"
    description: "Mute"
    onPressed: {
      if (!root.sink || !root.sink.audio) return
      root.sink.audio.muted = !root.sink.audio.muted
      root.report()
    }
  }

  GlobalShortcut {
    appid: "shell"
    name: "microphone-mute"
    description: "Mute microphone"
    onPressed: root.toggleMicrophone()
  }

  function toggleMicrophone() {
    if (!root.source || !root.source.audio) return
    root.source.audio.muted = !root.source.audio.muted
    root.osd.show(root.source.audio.muted ? "microphone-muted" : "microphone", -1, root.source.audio.muted ? "Microphone off" : "Microphone on")
  }

  IpcHandler {
    target: "audio"
    function microphoneMute(): void { root.toggleMicrophone() }
  }
}
