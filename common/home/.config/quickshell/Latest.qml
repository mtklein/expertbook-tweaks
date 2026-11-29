import QtQuick
import Quickshell.Io

Process {
  id: root
  property var waiting: null

  function send(command) {
    if (running) {
      waiting = command
      return
    }
    root.command = command
    running = true
  }

  onExited: {
    if (waiting === null) return
    var next = waiting
    waiting = null
    root.command = next
    running = true
  }
}
