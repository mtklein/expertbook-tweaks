import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire

Scope {
  id: root
  required property var osd
  function sinkFor(monitor) {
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

  function reportEverywhere() {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      var node = phones || sinkFor(monitors[i]) || Pipewire.defaultAudioSink
      if (!node || !node.audio) continue
      var percent = Math.round(node.audio.volume * 100)
      osd.showOn(String(monitors[i].name), Sound.muted ? "muted" : "volume", Sound.muted ? 0 : percent, Sound.muted ? "muted" : percent + "%")
    }
  }

  readonly property var screenSink: sinkFor(Hyprland.focusedMonitor)
  readonly property var phones: {
    var nodes = Pipewire.nodes.values
    for (var i = 0; i < nodes.length; i++) if (nodes[i].isSink && !nodes[i].isStream && nodes[i].audio && Sound.isHeadphones(nodes[i])) return nodes[i]
    return null
  }
  readonly property var sink: phones || screenSink || Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property bool microphoneMuted: Sound.microphoneMuted
  function showMicrophoneLight() {
    Quickshell.execDetached(["brightnessctl", "-q", "-d", "platform::micmute", "set", microphoneMuted ? "1" : "0"])
  }
  onMicrophoneMutedChanged: showMicrophoneLight()
  readonly property bool muted: Sound.muted
  function showMuteLight() {
    Quickshell.execDetached(["brightnessctl", "-q", "-d", "platform::mute", "set", muted ? "1" : "0"])
  }
  onMutedChanged: showMuteLight()
  Component.onCompleted: {
    showMicrophoneLight()
    showMuteLight()
  }

  property var playing: null
  property string playingOn: ""
  property double askedAt: 0
  property real pending: 0

  function nodeNamed(name) {
    var nodes = Pipewire.nodes.values
    for (var i = 0; i < nodes.length; i++) if (nodes[i].isSink && !nodes[i].isStream && String(nodes[i].name) === name) return nodes[i]
    return null
  }

  function report(node, screen) {
    if (!node || !node.audio) return
    var percent = Math.round(node.audio.volume * 100)
    if (screen !== "") osd.showOn(screen, Sound.muted ? "muted" : "volume", percent, percent + "%")
    else osd.show(Sound.muted ? "muted" : "volume", percent, percent + "%")
  }

  function apply(amount) {
    var node = playing && playing.audio ? playing : sink
    if (!node || !node.audio) return
    Sound.setMuted(false)
    node.audio.volume = Math.max(0, Math.min(1, Math.round((node.audio.volume + amount) * 20) / 20))
    report(node, playing && playing.audio ? playingOn : "")
  }

  function step(amount) {
    if (Date.now() - askedAt < 1500) {
      askedAt = Date.now()
      apply(amount)
      return
    }
    pending += amount
    if (!ask.running) ask.running = true
  }

  Process {
    id: ask
    command: ["screen-audio", "playing"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parts = String(text).trim().split(" ")
        root.playing = parts.length === 2 ? root.nodeNamed(parts[0]) : null
        root.playingOn = root.playing ? parts[1] : ""
        root.askedAt = Date.now()
        settle.restart()
      }
    }
  }

  Timer {
    id: settle
    interval: 1
    onTriggered: {
      var amount = root.pending
      root.pending = 0
      if (amount !== 0) root.apply(amount)
    }
  }

  PwObjectTracker {
    objects: [root.sink, root.source, root.playing]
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
      Sound.toggleMuted()
      root.reportEverywhere()
    }
  }

  GlobalShortcut {
    appid: "shell"
    name: "microphone-mute"
    description: "Mute microphone"
    onPressed: root.toggleMicrophone()
  }

  function toggleMicrophone() {
    var muted = !Sound.microphoneMuted
    Sound.setMicrophoneMuted(muted)
    root.osd.show(muted ? "microphone-muted" : "microphone", -1, muted ? "Microphone off" : "Microphone on")
  }

  IpcHandler {
    target: "audio"
    function microphoneMute(): void { root.toggleMicrophone() }
  }
}
