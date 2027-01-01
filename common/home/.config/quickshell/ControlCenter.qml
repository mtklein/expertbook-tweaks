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
  property var problems: []
  property var charge: ["full", "auto", "0", "100"]

  function duration(seconds) {
    var minutes = Math.round(seconds / 60)
    var hours = Math.floor(minutes / 60)
    minutes -= hours * 60
    return hours > 0 ? hours + "h " + (minutes < 10 ? "0" : "") + minutes + "m" : minutes + "m"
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

  Process {
    id: energy
    command: ["sh", "-c", "cat /sys/class/powercap/intel-rapl:0:0/energy_uj /sys/class/powercap/intel-rapl:0:1/energy_uj"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parts = String(text).trim().split("\n")
        if (parts.length < 2) return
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
    interval: root.meter && root.cpuWatts < 0 ? 600 : 2000
    running: root.open
    repeat: true
    triggeredOnStart: true
    onTriggered: energy.running = true
    onRunningChanged: if (!running) { root.meter = null; root.cpuWatts = -1; root.gpuWatts = -1 }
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
    id: healthRead
    command: ["cat", Quickshell.env("HOME") + "/.local/state/health.json"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var found = String(text).trim()
        root.problems = found === "" ? [] : JSON.parse(found).problems
      }
    }
  }

  IpcHandler {
    target: "health"
    function refresh(): void { healthRead.running = true }
  }

  Process {
    id: check
    command: ["test", "-e", root.flag]
    running: true
    onExited: function(code) { root.awake = code === 0 }
  }

  IpcHandler {
    target: "stayawake"
    function refresh(): void { check.running = true }
  }

  IpcHandler {
    target: "control"
    function toggle(): void { Panels.toggle("control", root) }
  }

  Row {
    id: row
    height: Theme.barHeight
    spacing: 4
    BarIcon {
      height: Theme.barHeight
      visible: Sound.muted
      text: Sound.headphones ? "󰟎" : "󰝟"
    }
    BarIcon {
      height: Theme.barHeight
      visible: root.problems.length > 0
      text: "󰀦"
      color: Theme.attention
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
    Weather { id: weather }
    Item { width: 6; height: 1 }
    Clock {}
  }

  MouseArea {
    anchors.fill: parent
    onClicked: mouse => {
      var at = mapToItem(weather, mouse.x, mouse.y)
      var x = mapToItem(null, mouse.x, 0).x
      if (weather.visible && at.x >= 0 && at.x < weather.width) Panels.toggle("weather", weather, x)
      else Panels.toggle("control", root, x)
    }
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
    panelWidth: Math.max(240, Panels.reach - gap)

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
      note: seconds > 0 && (root.charging || root.discharging) ? root.duration(seconds) : (root.charging ? "charging" : (root.discharging ? "on battery" : (root.charge[0] === "limited" ? "holding at " + root.charge[3] + "%" : "plugged in")))
      aside: Row {
        spacing: 8
        opacity: root.cpuWatts >= 0 ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 150 } }
        BarText { text: "󰍛 " + Math.max(0, root.cpuWatts).toFixed(1) + " W"; color: Theme.dimText; font.pixelSize: 11 }
        BarText { text: "󰢮 " + Math.max(0, root.gpuWatts).toFixed(1) + " W"; color: Theme.dimText; font.pixelSize: 11 }
      }
    }
    PanelRow {
      visible: root.plugged
      icon: "󰂃"
      label: "Charge to"
      strong: root.charge[1] !== "auto"
      note: root.charge[1] === "full" ? "100%" : "automatic (" + root.charge[3] + "%)"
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
    Repeater {
      model: root.problems
      PanelRow {
        required property var modelData
        icon: "󰀦"
        label: modelData.what
        strong: true
        onClicked: {
          Panels.close()
          Quickshell.execDetached(["ghostty", "-e", "health-check", "--pause"])
        }
      }
    }
    PanelRow {
      readonly property var names: ["Power saver", "Balanced", "Performance"]
      readonly property var order: root.plugged && PowerProfiles.hasPerformanceProfile
        ? [PowerProfile.PowerSaver, PowerProfile.Balanced, PowerProfile.Performance] : [PowerProfile.PowerSaver, PowerProfile.Balanced]
      icon: "󱐋"
      status: PowerProfiles.profile === PowerProfile.Performance ? "on" : (PowerProfiles.profile === PowerProfile.PowerSaver ? "idle" : "off")
      note: PowerProfiles.profile === PowerProfile.PowerSaver ? names[0] : (PowerProfiles.profile === PowerProfile.Performance ? names[2] : names[1])
      onClicked: PowerProfiles.profile = order[(order.indexOf(PowerProfiles.profile) + 1) % order.length]
    }
    PanelRow {
      icon: "󰅶"
      status: root.awake ? "on" : "off"
      note: root.awake ? "on" : "off"
      onClicked: Quickshell.execDetached(["stay-awake", "toggle"])
    }
  }
}
