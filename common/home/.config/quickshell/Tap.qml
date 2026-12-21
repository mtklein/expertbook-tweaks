import QtQuick

Rectangle {
  id: root
  property bool enabled: true
  property real grow: 0
  signal clicked()

  anchors.fill: parent
  anchors.margins: -grow
  z: -1
  radius: 4
  color: enabled && area.containsMouse ? Theme.hover : "transparent"

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    enabled: root.enabled
    onClicked: root.clicked()
  }
}
