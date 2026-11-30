import QtQuick
import Quickshell
import Quickshell.Io

BarIcon {
  id: root
  property double until: 0
  readonly property bool on: until > 0
  visible: on
  height: Theme.barHeight
  color: Theme.attention
  text: "󰌆"

  function left() { return until * 1000 - Date.now() }

  Process {
    id: check
    command: ["sh", "-c", "cat \"$XDG_RUNTIME_DIR/root-grant\" 2>/dev/null"]
    running: true
    stdout: StdioCollector {
      onStreamFinished: {
        var at = parseInt(String(text)) || 0
        root.until = at * 1000 > Date.now() ? at : 0
        if (root.on) expire.restart()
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
    onClicked: Quickshell.execDetached(["as-root", "--end"])
  }

  IpcHandler {
    target: "grant"
    function refresh(): void { check.running = true }
  }
}
