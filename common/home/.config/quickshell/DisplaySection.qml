import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

Column {
  id: root
  property bool active: false
  readonly property string home: Quickshell.env("HOME")
  readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR")
  readonly property real gamma: 2.2
  readonly property int coolest: 6600
  readonly property int warmest: 2500
  property var status: ({})
  property bool tied: true
  property int percent: 0
  property int kelvin: 0
  property string otherKelvin: "tied"
  property double quietUntil: 0
  property var scale: null
  readonly property var scaleNames: ["1.33×", "1.67×", "2×"]
  readonly property bool measured: status.white !== undefined
  readonly property var other: {
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) {
      var m = all[i].lastIpcObject || {}
      if (m.name && !/^eDP/.test(String(m.name)) && m.colorManagementPreset === "hdr") return m
    }
    return null
  }
  property bool externalsOff: false
  readonly property bool anyOther: {
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) if (!/^eDP/.test(String(all[i].name))) return true
    return false
  }
  readonly property bool lidOpen: {
    var all = Hyprland.monitors.values
    for (var i = 0; i < all.length; i++) if (/^eDP/.test(String(all[i].name))) return true
    return false
  }
  readonly property real otherNits: other ? other.sdrMaxLuminance * other.sdrBrightness : 0
  readonly property real otherLimit: 1000
  readonly property bool whiteTied: otherKelvin === "tied"
  width: parent ? parent.width : 0

  function refresh() {
    Hyprland.refreshMonitors()
    statusFile.reload()
    tiedFile.reload()
    if (!measured) level.running = true
    white.running = true
    if (other) otherWhite.running = true
  }

  function laptopPercent(nits) {
    return Math.max(0, Math.min(100, Math.round(Math.pow(nits / status.white, 1 / gamma) * 100)))
  }

  function setLaptop(value) {
    var wanted = Math.round(value * 100)
    if (wanted === percent) return
    percent = wanted
    quietUntil = Date.now() + 900
    laptopLevel.send(measured ? ["hdr-brightness", "--no-osd", "--monitor", "eDP-1", wanted + "%"] : ["brightness", "--no-osd", wanted + "%"])
    settle.restart()
  }

  function setOther(value) {
    var nits = Math.max(2, Math.pow(value, gamma) * otherLimit)
    otherLevel.send(["hyprctl", "eval", "beside_set(" + nits.toFixed(1) + ")"])
    settle.restart()
  }

  function setWhite(value, screen) {
    var k = Math.round((warmest + value * (coolest - warmest)) / 50) * 50
    if (screen && !whiteTied) {
      if (String(k) === otherKelvin) return
      otherKelvin = String(k)
      otherTint.send(["white-point", "--screen", String(other.model), String(k)])
    } else {
      if (k === kelvin) return
      kelvin = k
      tint.send(["white-point", "--no-osd", String(k)])
    }
  }

  onActiveChanged: if (active) refresh()
  onOtherChanged: if (active && other) otherWhite.running = true

  Timer {
    id: settle
    interval: 500
    onTriggered: root.refresh()
  }

  Latest { id: laptopLevel }
  Latest { id: otherLevel }
  Latest { id: tint }
  Latest { id: otherTint }

  FileView {
    id: statusFile
    path: root.runtime + "/ambient-display-status.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { root.status = JSON.parse(text()) } catch (e) { root.status = ({}) }
      if (Date.now() >= root.quietUntil && root.status.level !== undefined && root.status.level !== null) root.percent = Math.round(root.status.level)
    }
  }

  FileView {
    path: root.home + "/.local/state/display-scale"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var parts = text().trim().split(" ").map(Number)
      root.scale = parts.length === 3 ? { tied: parts[0] !== 0, laptop: parts[1], other: parts[2] } : null
    }
  }

  function setScale(which, value) {
    var index = Math.round(value * 2) + 1
    if (!scale) return
    if (which === "all" ? (scale.tied && scale.laptop === index && scale.other === index) : scale[which === "laptop" ? "laptop" : "other"] === index) return
    Quickshell.execDetached(["hyprctl", "eval", "display_scale('" + which + "', " + index + ")"])
  }

  FileView {
    path: root.home + "/.local/state/externals-off"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.externalsOff = parseFloat(text()) !== 0
  }

  FileView {
    id: tiedFile
    path: root.home + "/.local/state/beside-tied"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.tied = parseFloat(text()) !== 0
  }

  Process {
    id: level
    command: ["brightness"]
    stdout: StdioCollector { onStreamFinished: root.percent = parseInt(String(text)) || 0 }
  }

  Process {
    id: white
    command: ["white-point"]
    stdout: StdioCollector { onStreamFinished: root.kelvin = parseInt(String(text)) || 0 }
  }

  Process {
    id: otherWhite
    command: ["white-point", "--screen", root.other ? String(root.other.model) : ""]
    stdout: StdioCollector { onStreamFinished: root.otherKelvin = String(text).trim().split(" ")[0] || "tied" }
  }

  component Line: Item {
    id: line
    property string icon: ""
    property string label: ""
    property string note: ""
    property real value: 0
    property real held: -1
    property string fold: ""
    property bool bare: false
    property int notches: 0
    property bool live: true
    signal moved(real value)
    signal folded()
    width: root.width
    height: Theme.rowHeight
    Timer {
      id: release
      interval: 1100
      onTriggered: line.held = -1
    }
    BarIcon {
      id: glyph
      height: parent.height
      text: line.icon
    }
    BarText {
      id: name
      anchors.left: glyph.right
      anchors.verticalCenter: parent.verticalCenter
      width: 150
      elide: Text.ElideRight
      text: line.label
    }
    Slider {
      visible: !line.bare
      notches: line.notches
      live: line.live
      anchors.left: name.right
      anchors.right: amount.left
      anchors.rightMargin: 8
      value: line.held >= 0 ? line.held : line.value
      onMoved: function(v) {
        line.held = v
        release.restart()
        line.moved(v)
      }
    }
    BarText {
      id: amount
      anchors.right: chevron.left
      anchors.verticalCenter: parent.verticalCenter
      width: 58
      horizontalAlignment: Text.AlignRight
      color: Theme.dimText
      text: line.bare ? "" : line.note
    }
    BarIcon {
      id: chevron
      anchors.right: parent.right
      height: parent.height
      width: 26
      color: Theme.dimText
      text: line.fold === "open" ? "󰅃" : (line.fold === "closed" ? "󰅀" : "")
      MouseArea {
        anchors.fill: parent
        enabled: line.fold !== ""
        onClicked: line.folded()
      }
    }
  }

  readonly property bool pair: other !== null && lidOpen

  function tie(on) {
    if (tied === on) return
    tied = on
    Quickshell.execDetached(["hyprctl", "eval", "beside_tie(" + (on ? "true" : "false") + ")"])
    settle.restart()
  }

  function tieWhite(on) {
    if (whiteTied === on || !other) return
    otherKelvin = on ? "tied" : String(kelvin)
    Quickshell.execDetached(["white-point", "--screen", String(other.model), otherKelvin])
  }

  Line {
    visible: root.lidOpen
    icon: "󰃠"
    label: "Brightness"
    fold: !root.pair ? "" : (root.tied ? "closed" : "open")
    bare: root.pair && !root.tied
    value: root.percent / 100
    note: root.measured && root.status.nits ? Math.round(root.status.nits) + " nits" : root.percent + "%"
    onMoved: function(v) { root.setLaptop(v) }
    onFolded: root.tie(!root.tied)
  }

  Line {
    visible: root.other !== null && !root.lidOpen
    icon: "󰃠"
    label: "Brightness"
    value: Math.pow(Math.max(0, root.otherNits) / root.otherLimit, 1 / root.gamma)
    note: Math.round(root.otherNits) + " nits"
    onMoved: function(v) { root.setOther(v) }
  }

  Line {
    visible: root.pair && !root.tied
    label: "Laptop"
    value: root.percent / 100
    note: root.measured && root.status.nits ? Math.round(root.status.nits) + " nits" : root.percent + "%"
    onMoved: function(v) { root.setLaptop(v) }
  }

  Line {
    visible: root.pair && !root.tied
    label: root.other ? String(root.other.model) : ""
    value: Math.pow(Math.max(0, root.otherNits) / root.otherLimit, 1 / root.gamma)
    note: Math.round(root.otherNits) + " nits"
    onMoved: function(v) { root.setOther(v) }
  }

  Line {
    visible: root.kelvin > 0
    icon: "󰔏"
    label: "Temperature"
    fold: !root.pair ? "" : (root.whiteTied ? "closed" : "open")
    bare: root.pair && !root.whiteTied
    value: (root.kelvin - root.warmest) / (root.coolest - root.warmest)
    note: root.kelvin + " K"
    onMoved: function(v) { root.setWhite(v, false) }
    onFolded: root.tieWhite(!root.whiteTied)
  }

  Line {
    visible: root.kelvin > 0 && root.pair && !root.whiteTied
    label: "Laptop"
    value: (root.kelvin - root.warmest) / (root.coolest - root.warmest)
    note: root.kelvin + " K"
    onMoved: function(v) { root.setWhite(v, false) }
  }

  Line {
    visible: root.kelvin > 0 && root.pair && !root.whiteTied
    label: root.other ? String(root.other.model) : ""
    readonly property int shown: parseInt(root.otherKelvin) || root.kelvin
    value: (shown - root.warmest) / (root.coolest - root.warmest)
    note: shown + " K"
    onMoved: function(v) { root.setWhite(v, true) }
  }

  Line {
    visible: root.scale !== null && (root.lidOpen || root.other !== null)
    icon: "󰍉"
    label: "Size"
    notches: 3
    live: false
    readonly property bool both: root.pair && root.scale !== null
    readonly property int shown: root.scale ? (root.lidOpen ? root.scale.laptop : root.scale.other) : 1
    fold: !both ? "" : (root.scale.tied ? "closed" : "open")
    bare: both && !root.scale.tied
    value: (shown - 1) / 2
    note: root.scaleNames[shown - 1]
    onMoved: function(v) { root.setScale(root.pair ? "all" : (root.lidOpen ? "laptop" : "beside"), v) }
    onFolded: Quickshell.execDetached(["hyprctl", "eval", "display_scale_tie(" + (root.scale.tied ? "false" : "true") + ")"])
  }

  Line {
    visible: root.pair && root.scale !== null && !root.scale.tied
    label: "Laptop"
    notches: 3
    live: false
    value: root.scale ? (root.scale.laptop - 1) / 2 : 0
    note: root.scale ? root.scaleNames[root.scale.laptop - 1] : ""
    onMoved: function(v) { root.setScale("laptop", v) }
  }

  Line {
    visible: root.pair && root.scale !== null && !root.scale.tied
    label: root.other ? String(root.other.model) : ""
    notches: 3
    live: false
    value: root.scale ? (root.scale.other - 1) / 2 : 0
    note: root.scale ? root.scaleNames[root.scale.other - 1] : ""
    onMoved: function(v) { root.setScale("beside", v) }
  }

  PanelRow {
    visible: root.externalsOff || root.anyOther
    icon: root.externalsOff ? "󰶐" : "󰍹"
    label: "External display"
    note: root.externalsOff ? "off" : "on"
    onClicked: Quickshell.execDetached(["hyprctl", "eval", "display_externals(" + (root.externalsOff ? "true" : "false") + ")"])
  }
}
