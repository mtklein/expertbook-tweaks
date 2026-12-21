pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Pipewire

Singleton {
  id: root
  readonly property var outputs: devices(true)
  readonly property var inputs: devices(false)
  readonly property bool muted: outputs.length > 0 && outputs.every(function(n) { return n.audio && n.audio.muted })

  readonly property bool lidOpen: {
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) if (/^eDP/.test(String(all[i].name))) return true
    return all.length === 0
  }

  function devices(sink) {
    var all = Pipewire.nodes.values
    var out = []
    for (var i = 0; i < all.length; i++) {
      var n = all[i]
      if (n.isStream || !n.audio || n.isSink !== sink) continue
      if (/HDMI/i.test(String(n.name)) || /^mic\./.test(String(n.name))) continue
      out.push(n)
    }
    var apart = out.filter(function(n) { return !/\.pci-/.test(String(n.name)) })
    if (!lidOpen && apart.length > 0) out = apart
    out.sort(function(a, b) { return String(a.name).localeCompare(String(b.name)) })
    return out
  }

  property string picked: ""

  FileView {
    path: Quickshell.env("HOME") + "/.local/state/mic-choice"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.picked = text().trim()
  }

  function isChosen(node) {
    var current = Pipewire.defaultAudioSource
    if (current && !/^mic\./.test(String(current.name))) return current === node
    return String(node.name) === picked
  }

  function title(node) {
    var name = String(node.nickname || node.description || node.name)
    if (/^(Headphones|Headset Microphone)$/.test(name)) return "Headphones"
    return /^(Speaker|Microphones)$/.test(name) ? "Laptop" : name
  }

  function glyph(title) {
    if (title === "Laptop") return "󰌢"
    if (title === "Headphones") return "󰋎"
    var have = String(title).toLowerCase().split(/[^a-z0-9]+/)
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) {
      if (/^eDP/.test(String(all[i].name))) continue
      var wanted = String((all[i].lastIpcObject || {}).model || "").toLowerCase().split(/[^a-z0-9]+/).filter(function(w) { return w !== "" })
      if (wanted.length > 0 && wanted.every(function(w) { return have.indexOf(w) >= 0 })) return "󰍹"
    }
    return ""
  }

  readonly property bool microphoneMuted: {
    var source = Pipewire.defaultAudioSource
    if (source && source.audio && source.audio.muted) return true
    return inputs.some(function(n) { return isChosen(n) && n.audio.muted })
  }

  function setMicrophoneMuted(on) {
    var source = Pipewire.defaultAudioSource
    if (source && source.audio) source.audio.muted = on
    for (var i = 0; i < inputs.length; i++) inputs[i].audio.muted = on
  }

  function toggleMicrophoneMuted() { setMicrophoneMuted(!microphoneMuted) }

  function isHeadphones(node) {
    return !!node && (/^bluez_/.test(String(node.name)) || title(node) === "Headphones")
  }

  readonly property bool headphones: isHeadphones(Pipewire.defaultAudioSink)

  function setMuted(on) {
    for (var i = 0; i < outputs.length; i++) if (outputs[i].audio) outputs[i].audio.muted = on
  }

  function toggleMuted() { setMuted(!muted) }

  readonly property var streams: {
    var all = Pipewire.nodes.values
    var out = []
    for (var i = 0; i < all.length; i++) {
      var n = all[i]
      if (!n.isStream || !n.isSink || !n.audio) continue
      if (/^(bridge|mic)\./.test(String(n.name))) continue
      out.push(n)
    }
    return out
  }

  readonly property var apps: {
    var order = []
    var found = {}
    for (var i = 0; i < streams.length; i++) {
      var n = streams[i]
      var name = String((n.properties && n.properties["application.name"]) || n.nickname || n.description || n.name)
      if (!found[name]) {
        found[name] = { name: name, nodes: [] }
        order.push(found[name])
      }
      found[name].nodes.push(n)
    }
    order.sort(function(a, b) { return a.name.localeCompare(b.name) })
    return order
  }

  PwObjectTracker {
    objects: root.outputs.concat(root.inputs).concat(root.streams)
  }

  property var seen: ({})
  property bool known: false
  property bool lastMuted: false
  property bool lastMicrophoneMuted: false

  function settled() {
    return outputs.concat(inputs).every(function(n) { return seen[String(n.name)] })
  }

  onMutedChanged: if (known && settled()) lastMuted = muted
  onMicrophoneMutedChanged: if (known && settled()) lastMicrophoneMuted = microphoneMuted
  onOutputsChanged: adopt.restart()
  onInputsChanged: adopt.restart()

  Timer {
    id: adopt
    interval: 400
    running: true
    onTriggered: {
      var all = root.outputs.concat(root.inputs)
      if (!all.every(function(n) { return n.ready })) {
        restart()
        return
      }
      var now = {}
      for (var i = 0; i < all.length; i++) {
        var n = all[i]
        var name = String(n.name)
        now[name] = true
        if (root.known && !root.seen[name]) n.audio.muted = n.isSink ? root.lastMuted : root.lastMicrophoneMuted
      }
      root.seen = now
      if (!root.known) {
        root.lastMuted = root.muted
        root.lastMicrophoneMuted = root.microphoneMuted
        root.known = true
      }
    }
  }
}
