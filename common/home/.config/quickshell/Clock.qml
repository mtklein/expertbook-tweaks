import QtQuick
import Quickshell

BarText {
  height: Theme.barHeight
  text: Qt.formatDateTime(clock.date, "ddd MMM d   h:mm AP")
  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }
}
