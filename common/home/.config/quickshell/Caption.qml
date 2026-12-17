import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  property string locked: ""
  property string pending: ""

  function plain(words) {
    return words.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  }
  property bool listening: false
  property bool hearing: false

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/listen-caption"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var all = text()
      root.listening = all.length > 0
      var lines = all.split("\n")
      root.hearing = lines[0] === "listening" || lines[0] === "open"
      var parts = lines.slice(1).join("\n").split("\t")
      root.locked = parts[0].trim()
      root.pending = parts.length > 1 ? parts[1].trim() : ""
    }
    onLoadFailed: {
      root.listening = false
      root.hearing = false
      root.locked = ""
      root.pending = ""
    }
  }

  PanelWindow {
    Swallow {}
    visible: root.listening
    screen: {
      var monitor = Hyprland.focusedMonitor
      var screens = Quickshell.screens
      for (var i = 0; i < screens.length; i++) if (monitor && screens[i].name === monitor.name) return screens[i]
      return screens.length > 0 ? screens[0] : null
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-caption"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors.bottom: true
    margins.bottom: 40
    implicitWidth: Math.min(900, (screen ? screen.width : 1200) - 80)
    implicitHeight: Math.ceil(4 * 15 * 1.35) + 2 * Theme.pad + 4
    mask: Region {}

    Rectangle {
      id: box
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      width: Math.min(parent.width, words.implicitWidth + 2 * Theme.pad + 22)
      height: window.height + 2 * Theme.pad
      Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      radius: Theme.radius * 2
      color: Theme.panelBackground
      opacity: 0.94

      Rectangle {
        id: dot
        width: 8
        height: 8
        radius: 4
        color: root.hearing ? Theme.active : Theme.dimText
        anchors.left: parent.left
        anchors.leftMargin: Theme.pad
        anchors.top: parent.top
        anchors.topMargin: Theme.pad + 5
      }

      Item {
        id: window
        anchors.left: dot.right
        anchors.leftMargin: 10
        anchors.top: parent.top
        anchors.topMargin: Theme.pad
        width: words.width
        height: Math.min(words.implicitHeight, 4 * words.implicitHeight / Math.max(1, words.lineCount))
        clip: true

        Text {
          id: words
          anchors.bottom: parent.bottom
          width: Math.min(implicitWidth, box.parent.width - 2 * Theme.pad - 18)
          textFormat: Text.StyledText
          text: root.locked === "" && root.pending === "" ? (root.hearing ? "Listening…" : "Starting the microphone…")
            : root.plain(root.locked) + (root.locked !== "" && root.pending !== "" ? " " : "")
              + "<font color=\"" + Theme.dimText + "\">" + root.plain(root.pending) + "</font>"
          color: root.locked === "" && root.pending === "" ? Theme.dimText : Theme.barText
          font.family: Theme.textFont
          font.pixelSize: 15
          lineHeight: 1.35
          lineHeightMode: Text.ProportionalHeight
          wrapMode: Text.Wrap
        }
      }
    }
  }
}
