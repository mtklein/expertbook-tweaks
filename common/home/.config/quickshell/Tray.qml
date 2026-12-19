import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets

Row {
  height: Theme.barHeight
  Repeater {
    model: SystemTray.items
    Item {
      id: entry
      required property var modelData
      width: Theme.slot
      height: Theme.barHeight
      readonly property bool claude: modelData.id.startsWith("Claude_status_icon")
      IconImage {
        anchors.centerIn: parent
        implicitSize: 14
        source: entry.claude ? "file://" + Quickshell.env("HOME") + "/claude-desktop/root/usr/lib/claude-desktop/resources/TrayIconLinux-Dark.png" : entry.modelData.icon
      }
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: function(mouse) {
          if (mouse.button === Qt.RightButton && entry.modelData.hasMenu) {
            var point = entry.mapToItem(null, 0, 0)
            entry.modelData.display(entry.QsWindow.window, point.x, point.y)
          } else {
            entry.modelData.activate()
          }
        }
      }
    }
  }
}
