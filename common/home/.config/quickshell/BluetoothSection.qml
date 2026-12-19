import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io

Column {
  id: root
  property bool active: false
  property bool expanded: false
  width: parent ? parent.width : 0
  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool on: adapter !== null && adapter.enabled
  readonly property bool panelOpen: active && expanded
  readonly property var devices: {
    var all = Bluetooth.devices ? Bluetooth.devices.values.slice() : []
    all = all.filter(function(d) { return d.paired || d.connected || root.title(d) !== "" })
    all.sort(function(a, b) {
      if (a.connected !== b.connected) return a.connected ? -1 : 1
      if (a.paired !== b.paired) return a.paired ? -1 : 1
      return root.title(a).localeCompare(root.title(b))
    })
    return all
  }
  function title(device) {
    var name = (device.name || device.deviceName || "").trim()
    return /^([0-9A-F]{2}-){5}[0-9A-F]{2}$/i.test(name) ? "" : name
  }

  property string forgetting: ""
  property var levels: ({})
  readonly property var steps: ["󰂎", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]
  readonly property var glyphs: ({ critical: "󰁺", low: "󰁼", normal: "󰁿", high: "󰂁", full: "󰁹" })

  Process {
    id: read
    command: ["sh", "-c", "for p in /sys/class/power_supply/*/; do [ -e $p/capacity ] || [ ! -e $p/capacity_level ] || echo \"$(sed -n 's/^HID_UNIQ=//p' $p/device/uevent) $(cat $p/capacity_level)\"; done"]
    stdout: StdioCollector {
      onStreamFinished: {
        var found = {}
        var lines = String(text).trim().split("\n")
        for (var i = 0; i < lines.length; i++) {
          var parts = lines[i].split(" ")
          if (parts.length === 2 && parts[0] !== "") found[parts[0].toLowerCase()] = parts[1].toLowerCase()
        }
        root.levels = found
      }
    }
  }

  Timer {
    interval: 30000
    repeat: true
    triggeredOnStart: true
    running: root.panelOpen
    onTriggered: read.running = true
  }

  readonly property bool connected: devices.some(function(d) { return d.connected })


  onPanelOpenChanged: {
    forgetting = ""
    if (adapter && on) adapter.discovering = panelOpen
  }
  onOnChanged: if (adapter && on && panelOpen) adapter.discovering = true



  PanelRow {
    visible: root.adapter !== null
    icon: !root.on ? "󰂲" : (root.connected ? "󰂱" : "󰂯")
    status: !root.on ? "off" : (root.connected ? "on" : "idle")
    note: !root.on ? "off" : (root.connected ? root.title(root.devices[0]) : "idle")
    noteItalic: root.on && !root.connected
    fold: !root.on ? "" : (root.expanded ? "open" : "closed")
    onFolded: root.expanded = !root.expanded
    onClicked: Quickshell.execDetached(["rfkill", root.on ? "block" : "unblock", "bluetooth"])
  }

  PanelList {
    rows: 6
    visible: root.on && root.expanded && root.devices.length > 0
    Repeater {
      model: root.on && root.expanded ? root.devices : []
      PanelRow {
        id: row
        required property var modelData
        icon: modelData.connected ? "󰂱" : (modelData.paired ? "󰂯" : "󰐕")
        label: root.title(modelData) || modelData.address
        status: modelData.connected ? "on" : "idle"
        note: {
          if (root.forgetting === modelData.address) return "forget?"
          if (modelData.pairing) return "pairing…"
          if (modelData.state === BluetoothDeviceState.Connecting) return "connecting…"
          if (modelData.state === BluetoothDeviceState.Disconnecting) return "disconnecting…"
          if (modelData.connected) return modelData.batteryAvailable ? root.steps[Math.max(0, Math.min(10, Math.round(modelData.battery * 10)))] : (root.glyphs[root.levels[String(modelData.address).toLowerCase()]] || "connected")
          return modelData.paired ? "" : "new"
        }
        onRightClicked: root.forgetting = modelData.paired && root.forgetting !== modelData.address ? modelData.address : ""
        onClicked: {
          if (root.forgetting === modelData.address) {
            root.forgetting = ""
            modelData.forget()
            return
          }
          root.forgetting = ""
          if (modelData.connected) modelData.disconnect()
          else if (modelData.paired) modelData.connect()
          else {
            modelData.trusted = true
            modelData.pair()
          }
        }
      }
    }
  }

  PanelRow {
    clickable: false
    visible: root.on && root.expanded && root.devices.length === 0
    label: "Looking for devices…"
  }
}
