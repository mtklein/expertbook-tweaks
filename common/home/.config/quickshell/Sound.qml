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

  property bool hushed: false

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/dictation-hushed"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.hushed = text().trim() !== ""
    onLoadFailed: root.hushed = false
  }

  property bool wakeWord: false
  property string replies: "always"

  FileView {
    id: repliesFile
    path: Quickshell.env("HOME") + "/.local/state/listen-for-replies"
    printErrors: false
    onLoaded: root.replies = text().trim()
    onLoadFailed: root.replies = "always"
  }

  FileView {
    id: wakeWordFile
    path: Quickshell.env("HOME") + "/.local/state/wake-word"
    printErrors: false
    onLoaded: root.wakeWord = text().trim() === "on"
    onLoadFailed: root.wakeWord = false
  }

  property bool assistantApp: false

  FileView {
    id: assistantFile
    path: Quickshell.env("HOME") + "/.local/state/assistant-app"
    printErrors: false
    onLoaded: root.assistantApp = true
    onLoadFailed: root.assistantApp = false
  }

  property bool roomNoisy: false

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/listen-room"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.roomNoisy = text().trim() === "noisy"
    onLoadFailed: root.roomNoisy = false
  }

  IpcHandler {
    target: "wakeword"
    function refresh(): void { wakeWordFile.reload(); repliesFile.reload(); assistantFile.reload() }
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
