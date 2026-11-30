import QtQuick
import Quickshell
import Quickshell.Io

BarIcon {
  id: root
  property double until: 0
  property bool held: false
  readonly property bool on: held || until > 0
  visible: on
  height: Theme.barHeight
  color: held ? "#ff453a" : Theme.attention
  text: "󰌆"

  function left() { return until * 1000 - Date.now() }

  Process {
    id: check
    command: ["sh", "-c", "cat \"$XDG_RUNTIME_DIR/root-grant\" 2>/dev/null"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var at = parseInt(String(text)) || 0
        root.held = String(text).trim() === "held"
        root.until = at * 1000 > Date.now() ? at : 0
        if (root.until > 0) expire.restart()
        else expire.stop()
      }
    }
  }

  Timer {
    id: expire
    interval: Math.max(500, root.left() + 500)
    onTriggered: check.running = true
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: mouse => Quickshell.execDetached(["as-root", mouse.button === Qt.RightButton ? (root.held ? "--timed" : "--hold") : "--end"])
  }

  IpcHandler {
    target: "grant"
    function refresh(): void { check.running = true }
  }
}
