import QtQuick
import Quickshell
import Quickshell.Io

BarIcon {
  id: root
  property bool held: false
  property bool on: false
  visible: on
  height: Theme.barHeight
  color: held ? "#ff453a" : Theme.attention
  text: "󰌆"

  Process {
    id: check
    command: ["sh", "-c", "cat \"$XDG_RUNTIME_DIR/root-grant\" 2>/dev/null"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var now = String(text).trim()
        root.held = now === "held"
        root.on = now === "held" || now === "turn"
      }
    }
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: mouse => Quickshell.execDetached(["as-root", mouse.button === Qt.RightButton ? (root.held ? "--turn" : "--hold") : "--end"])
  }

  IpcHandler {
    target: "grant"
    function refresh(): void { check.running = true }
  }
}
