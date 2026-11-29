pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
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
      if (/HDMI/i.test(String(n.name))) continue
      out.push(n)
    }
    var apart = out.filter(function(n) { return !/\.pci-/.test(String(n.name)) })
    if (!lidOpen && apart.length > 0) out = apart
    out.sort(function(a, b) { return String(a.name).localeCompare(String(b.name)) })
    return out
  }

  function title(node) {
    var name = String(node.nickname || node.description || node.name)
    return /^(Speaker|Microphones)$/.test(name) ? "Laptop" : name
  }

  function setMuted(on) {
    for (var i = 0; i < outputs.length; i++) if (outputs[i].audio) outputs[i].audio.muted = on
  }

  function toggleMuted() { setMuted(!muted) }

  PwObjectTracker {
    objects: root.outputs.concat(root.inputs)
  }
}
