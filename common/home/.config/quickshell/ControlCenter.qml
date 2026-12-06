import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

Item {
  id: root
  readonly property bool open: Panels.open === "control" && Panels.owner === root
  readonly property var battery: UPower.displayDevice
  readonly property real level: battery ? battery.percentage : 1
  readonly property bool plugged: !UPower.onBattery
  readonly property real rate: battery ? Math.abs(battery.changeRate) : 0
  readonly property bool charging: battery && battery.state === UPowerDeviceState.Charging
  readonly property bool discharging: battery && battery.state === UPowerDeviceState.Discharging
  readonly property string flag: Quickshell.env("HOME") + "/.local/state/stay-awake"
  property bool awake: false
  property string reboot: ""
  property var charge: ["full", "auto", "0"]

  function duration(seconds) {
    var minutes = Math.round(seconds / 60)
    var hours = Math.floor(minutes / 60)
    minutes -= hours * 60
    return hours > 0 ? hours + " h " + (minutes < 10 ? "0" : "") + minutes + " min" : minutes + " min"
  }

  function batteryGlyph() {
    var plain = ["󰂎", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰂂", "󰁹"]
    var powered = ["󰢟", "󰢜", "󰂆", "󰂇", "󰂈", "󰢝", "󰂉", "󰢞", "󰂊", "󰂋", "󰂅"]
    var i = Math.max(0, Math.min(10, Math.round(level * 10)))
    return plugged ? powered[i] : plain[i]
  }

  height: Theme.barHeight
  width: row.width

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/charge-limit"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.charge = text().trim().split(" ")
  }

  property var meter: null
  property real cpuWatts: -1
  property real gpuWatts: -1
  property real allWatts: 0
  property bool onlyWhole: false

  Process {
    id: energy
    command: ["sh", "-c", "cat /sys/class/powercap/intel-rapl:0:0/energy_uj /sys/class/powercap/intel-rapl:0:1/energy_uj /sys/class/power_supply/BAT*/power_now"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parts = String(text).trim().split("\n")
        root.onlyWhole = parts.length === 1 && Number(parts[0]) > 0
        if (root.onlyWhole) root.allWatts = Number(parts[0]) / 1e6
        if (parts.length < 2) return
        root.allWatts = parts.length > 2 ? Number(parts[2]) / 1e6 : 0
        var now = { at: Date.now(), cpu: Number(parts[0]), gpu: Number(parts[1]) }
        var last = root.meter
        root.meter = now
        if (!last) return
        var seconds = (now.at - last.at) / 1000
        if (seconds < 0.5 || now.cpu < last.cpu || now.gpu < last.gpu) return
        root.cpuWatts = (now.cpu - last.cpu) / 1e6 / seconds
        root.gpuWatts = (now.gpu - last.gpu) / 1e6 / seconds
      }
    }
  }

  Timer {
    interval: 2000
    running: root.open
    repeat: true
    triggeredOnStart: true
    onTriggered: energy.running = true
    onRunningChanged: if (!running) { root.meter = null; root.cpuWatts = -1; root.gpuWatts = -1 }
  }

  property string wifiSave: ""

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/wifi-save"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.wifiSave = text().trim()
  }

  Process {
    command: ["wifi-save", "apply"]
    running: true
  }

  Process {
    id: rebootCheck
    command: ["reboot-needed"]
    stdout: StdioCollector {
      onStreamFinished: root.reboot = String(text).trim()
    }
  }

  Timer {
    interval: 60 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: rebootCheck.running = true
  }

  Process {
    id: check
    command: ["test", "-e", root.flag]
    running: true
    onExited: function(code) { root.awake = code === 0 }
  }

  property bool spoken: false

  Process {
    id: spokenCheck
    command: ["test", "-e", Quickshell.env("HOME") + "/.local/state/speak-replies"]
    running: true
    onExited: function(code) { root.spoken = code === 0 }
  }

  Process {
    id: spokenToggle
    command: ["speak-replies", "toggle"]
    onExited: spokenCheck.running = true
  }

  onOpenChanged: if (open) spokenCheck.running = true

  IpcHandler {
    target: "stayawake"
    function refresh(): void { check.running = true }
  }

  IpcHandler {
    target: "control"
    function toggle(): void { Panels.toggle("control", root) }
  }

  IpcHandler {
    target: "mic"
    function refresh(): void { microphone.reload() }
  }

  Row {
    id: row
    height: Theme.barHeight
    spacing: 4
    BarIcon {
      height: Theme.barHeight
      visible: Sound.muted
      text: "󰝟"
    }
    BarIcon {
      height: Theme.barHeight
      visible: root.reboot !== ""
      text: "󰜉"
      color: Theme.attention
    }
    BarIcon {
      height: Theme.barHeight
      visible: root.awake
      text: "󰅶"
    }
    BarIcon {
      height: Theme.barHeight
      visible: !wifi.on || wifi.current === null
      text: wifi.on ? "󰤮" : "󰤭"
    }
    Row {
      height: Theme.barHeight
      spacing: 2
      visible: !root.plugged || (root.charging && root.level < 0.97)
      readonly property color tone: !root.plugged && root.level <= 0.1 ? Theme.active : Theme.barText
      BarIcon {
        height: Theme.barHeight
        width: 20
        text: root.batteryGlyph()
        color: parent.tone
      }
      BarText {
        height: Theme.barHeight
        text: Math.round(root.level * 100) + "%"
        color: parent.tone
      }
    }
    Weather {}
    Item { width: 6; height: 1 }
    Clock {}
  }

  MouseArea {
    anchors.fill: parent
    onClicked: Panels.toggle("control", root)
  }

  component Gap: Item {
    width: parent ? parent.width : 0
    height: 9
    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      x: 8
      width: parent.width - 16
      height: 1
      color: Theme.hover
    }
  }

  Panel {
    name: "control"
    anchorItem: root
    panelWidth: 400
    modal: false

    WifiSection {
      id: wifi
      active: root.open
    }
    BluetoothSection {
      active: root.open
    }
    Gap {}
    SoundSection {
      active: root.open
    }
    MicSection {
      id: microphone
    }
    PanelRow {
      icon: "󰔊"
      label: "Spoken replies"
      strong: root.spoken
      note: root.spoken ? "on" : "off"
      onClicked: spokenToggle.running = true
    }
    Gap {}
    DisplaySection {
      active: root.open
    }
    Gap {}
    PanelRow {
      clickable: false
      icon: root.batteryGlyph()
      label: Math.round(root.level * 100) + "%" + (root.rate >= 0.05 && root.charging ? "   " + root.rate.toFixed(1) + " W in" : "")
      readonly property real seconds: root.battery ? (root.charging ? root.battery.timeToFull : root.battery.timeToEmpty) : 0
      note: seconds > 0 && (root.charging || root.discharging) ? root.duration(seconds) + (root.charging ? " until full" : " left") : (root.charging ? "charging" : (root.discharging ? "on battery" : (root.charge[0] === "limited" ? "holding at 80%" : "plugged in")))
    }
    PanelRow {
      readonly property real rest: root.allWatts - root.cpuWatts - root.gpuWatts
      readonly property bool whole: root.discharging && rest > 0
      visible: root.cpuWatts >= 0 || (root.onlyWhole && root.discharging)
      clickable: false
      icon: whole || root.onlyWhole ? "󰌢" : "󰍛"
      label: root.onlyWhole ? root.allWatts.toFixed(1) + " W" : whole
        ? root.allWatts.toFixed(1) + " W  =  󰍛 " + root.cpuWatts.toFixed(1) + "  +  󰢮 " + root.gpuWatts.toFixed(1) + "  +  " + rest.toFixed(1) + " other"
        : root.cpuWatts.toFixed(1) + " W     󰢮  " + root.gpuWatts.toFixed(1) + " W"
    }
    PanelRow {
      readonly property bool held: root.charge[0] === "limited"
      visible: root.plugged
      icon: "󰂃"
      label: "Charge to"
      strong: root.charge[1] !== "auto"
      note: root.charge[1] === "full" ? "100%" : (held ? "automatic (80%)" : "automatic (100%)")
      onClicked: Quickshell.execDetached(["charge-limit", "cycle"])
    }
    PanelRow {
      visible: root.reboot !== ""
      icon: "󰜉"
      label: "Restart to finish the update"
      note: root.reboot
      strong: true
      onClicked: Quickshell.execDetached(["session-end", "reboot"])
    }
    PanelRow {
      readonly property var names: ["Power saver", "Balanced", "Performance"]
      readonly property var order: root.plugged && PowerProfiles.hasPerformanceProfile
        ? [PowerProfile.PowerSaver, PowerProfile.Balanced, PowerProfile.Performance] : [PowerProfile.PowerSaver, PowerProfile.Balanced]
      icon: "󱐋"
      label: "Power mode"
      strong: PowerProfiles.profile === PowerProfile.Performance
      note: PowerProfiles.profile === PowerProfile.PowerSaver ? names[0] : (PowerProfiles.profile === PowerProfile.Performance ? names[2] : names[1])
      onClicked: PowerProfiles.profile = order[(order.indexOf(PowerProfiles.profile) + 1) % order.length]
    }
    PanelRow {
      visible: root.wifiSave !== ""
      icon: "󱚿"
      label: "Wi-Fi power save"
      strong: root.wifiSave !== "on"
      note: root.wifiSave
      onClicked: Quickshell.execDetached(["wifi-save", "toggle"])
    }
    PanelRow {
      icon: "󰅶"
      label: "Stay awake"
      strong: root.awake
      note: root.awake ? "on" : "off"
      onClicked: Quickshell.execDetached(["stay-awake", "toggle"])
    }
  }
}
