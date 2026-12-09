pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Singleton {
  id: root
  property bool waiting: false
  readonly property bool slow: waiting && !delay.running

  function start() {
    waiting = true
    delay.restart()
    giveUp.restart()
  }

  function done() {
    waiting = false
    delay.stop()
    giveUp.stop()
  }

  Timer {
    id: delay
    interval: 1000
  }

  Timer {
    id: giveUp
    interval: 20000
    onTriggered: root.done()
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && String(event.name) === "openwindow") root.done()
    }
  }

  IpcHandler {
    target: "launching"
    function start(): void { root.start() }
  }
}
