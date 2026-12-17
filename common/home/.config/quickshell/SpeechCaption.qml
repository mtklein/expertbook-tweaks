import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  property var words: []
  property var at: []
  property int spoken: 0
  property string silent: ""

  function clear() {
    next.stop()
    expire.stop()
    words = []
    at = []
    spoken = 0
    silent = ""
  }

  function plain(words) {
    return words.join(" ").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  }

  function follow() {
    var now = Date.now()
    var n = 0
    while (n < at.length && at[n] !== null && at[n] <= now) n++
    spoken = n
    if (n < at.length && at[n] !== null) {
      next.interval = Math.max(1, at[n] - now)
      next.restart()
    } else next.stop()
  }

  Timer {
    id: next
    onTriggered: root.follow()
  }

  Timer {
    id: expire
    onTriggered: root.clear()
  }

  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/speech-caption"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var said = JSON.parse(text())
      if (said.silent !== undefined) {
        root.clear()
        if (said.until <= Date.now()) return
        root.silent = said.silent
        expire.interval = said.until - Date.now()
        expire.restart()
        return
      }
      expire.stop()
      root.silent = ""
      root.at = said.at
      root.words = said.words
      root.follow()
    }
    onLoadFailed: root.clear()
  }

  PanelWindow {
    Swallow {}
    visible: root.words.length > 0 || root.silent !== ""
    screen: {
      var monitor = Hyprland.focusedMonitor
      var screens = Quickshell.screens
      for (var i = 0; i < screens.length; i++) if (monitor && screens[i].name === monitor.name) return screens[i]
      return screens.length > 0 ? screens[0] : null
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-speech"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors.top: true
    margins.top: Theme.barHeight + 14
    implicitWidth: Math.min(900, (screen ? screen.width : 1200) - 80)
    implicitHeight: Math.ceil(20 * 15 * 1.35) + 2 * Theme.pad + 4
    mask: Region {}

    Rectangle {
      id: box
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(parent.width, full.implicitWidth + 2 * Theme.pad)
      height: view.height + 2 * Theme.pad
      Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
      radius: Theme.radius * 2
      color: Theme.panelBackground
      opacity: 0.94

      Item {
        id: view
        readonly property real line: full.implicitHeight / Math.max(1, full.lineCount)
        x: Theme.pad
        y: Theme.pad
        width: full.width
        height: Math.min(full.implicitHeight, (root.silent !== "" ? 20 : 5) * line)
        clip: true

        Text {
          id: full
          y: root.silent !== "" ? 0 : -Math.max(0, Math.min(implicitHeight - view.height, so_far.implicitHeight - 3 * view.line))
          Behavior on y { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
          width: Math.min(implicitWidth, box.parent.width - 2 * Theme.pad)
          textFormat: Text.StyledText
          text: root.silent !== "" ? root.plain([root.silent]).replace(/\n/g, "<br>") : root.plain(root.words.slice(0, root.spoken)) + (root.spoken > 0 ? " " : "")
            + "<font color=\"" + Theme.dimText + "\">" + root.plain(root.words.slice(root.spoken)) + "</font>"
          color: Theme.barText
          font.family: Theme.textFont
          font.pixelSize: 15
          lineHeight: 1.35
          lineHeightMode: Text.ProportionalHeight
          wrapMode: Text.Wrap
        }

        Text {
          id: so_far
          visible: false
          width: full.width
          textFormat: Text.StyledText
          text: root.plain(root.words.slice(0, root.spoken))
          font: full.font
          lineHeight: full.lineHeight
          lineHeightMode: full.lineHeightMode
          wrapMode: full.wrapMode
        }
      }
    }
  }
}
