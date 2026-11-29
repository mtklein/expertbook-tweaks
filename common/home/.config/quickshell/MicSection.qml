import QtQuick
import Quickshell
import Quickshell.Io

Column {
  id: root
  property bool active: false
  property bool expanded: false
  width: parent ? parent.width : 0
  property bool echo: false
  property bool isolate: false
  readonly property bool busy: change.running


  function read(text) {
    echo = /^echo on$/m.test(text)
    isolate = /^isolate on$/m.test(text)
  }

  function flip(name) {
    if (busy) return
    change.command = ["mic-mode", name, "toggle"]
    change.running = true
  }

  Process {
    id: status
    command: ["mic-mode", "status"]
    running: true
    stdout: StdioCollector { onStreamFinished: root.read(String(text)) }
  }

  Process {
    id: change
    stdout: StdioCollector { onStreamFinished: root.read(String(text)) }
  }

  function reload() { status.running = true }



  PanelRow {
    icon: "󱄠"
    label: "Echo cancellation"
    strong: root.echo
    note: root.echo ? "on" : "off"
    onClicked: root.flip("echo")
  }

  PanelRow {
    icon: "󰗋"
    label: "Voice isolation"
    strong: root.isolate
    note: root.isolate ? "on" : "off"
    onClicked: root.flip("isolate")
  }
}
