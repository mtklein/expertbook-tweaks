import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  signal popped(string screen, string name, int amount, string text)

  function focused() {
    var monitor = Hyprland.focusedMonitor
    return monitor ? String(monitor.name) : ""
  }

  function show(name, amount, text) { popped(focused(), name, amount, text) }
  function showOn(screen, name, amount, text) { popped(screen, name, amount, text) }

  IpcHandler {
    target: "osd"
    function pop(name: string, amount: int, text: string): void { root.show(name, amount, text) }
    function popOn(screen: string, name: string, amount: int, text: string): void { root.showOn(screen, name, amount, text) }
    function popExcept(models: string, name: string, amount: int, text: string): void {
      var skip = models.split(",").filter(function(m) { return m !== "" })
      var screens = Quickshell.screens
      for (var i = 0; i < screens.length; i++) {
        var model = String(screens[i].model || "")
        if (!skip.some(function(m) { return model.indexOf(m) >= 0 })) root.showOn(String(screens[i].name), name, amount, text)
      }
    }
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      Swallow {}
      id: window
      required property var modelData
      property string icon: ""
      property int value: -1
      property string label: ""
      property bool shown: false

      Connections {
        target: root
        function onPopped(screen, name, amount, text) {
          if (screen !== "*" && screen !== String(window.modelData.name)) return
          var glyphs = {
            "brightness": "󰃠",
            "white-point": "󰔏",
            "keyboard": "󰌌",
            "stay-awake": "󰅶",
            "wake-word": "󰗋",
            "scale": "󰍹",
            "volume": amount > 66 ? "󰕾" : (amount > 33 ? "󰖀" : "󰕿"),
            "muted": "󰝟",
            "microphone": "󰍬",
            "microphone-muted": "󰍭"
          }
          window.icon = glyphs[name] || name
          window.value = amount
          window.label = text
          window.shown = true
          hide.restart()
        }
      }

      screen: modelData
      visible: shown
      color: "transparent"
      anchors.bottom: true
      margins.bottom: 40
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.namespace: "shell-osd"
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}
      implicitWidth: 420
      implicitHeight: card.height

      Timer {
        id: hide
        interval: 1200
        onTriggered: window.shown = false
      }

      Rectangle {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        width: row.width + 32
        height: 44
        Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        color: Theme.panelBackground
        radius: Theme.radius

        Row {
          id: row
          anchors.centerIn: parent
          spacing: 12

          BarIcon {
            anchors.verticalCenter: parent.verticalCenter
            font.pixelSize: 18
            text: window.icon
          }

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            visible: window.value >= 0
            width: 142
            height: 4
            radius: 2
            color: Theme.hover
            Rectangle {
              width: parent.width * Math.max(0, Math.min(100, window.value)) / 100
              Behavior on width { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
              height: parent.height
              radius: 2
              color: Theme.barText
            }
          }

          BarText {
            anchors.verticalCenter: parent.verticalCenter
            visible: window.label !== ""
            width: window.value >= 0 ? 44 : implicitWidth
            horizontalAlignment: window.value >= 0 ? Text.AlignRight : Text.AlignLeft
            font.pixelSize: 13
            text: window.label
          }
        }
      }
    }
  }
}
