import QtQuick

Item {
  id: root
  property real value: 0
  property bool live: true
  signal moved(real value)
  height: Theme.rowHeight
  implicitWidth: 120

  Rectangle {
    id: track
    anchors.verticalCenter: parent.verticalCenter
    width: parent.width
    height: 4
    radius: 2
    color: Theme.hover
    Rectangle {
      width: Math.max(0, Math.min(1, root.value)) * parent.width
      height: parent.height
      radius: 2
      color: Theme.selected
    }
  }

  Rectangle {
    x: Math.max(0, Math.min(1, root.value)) * (root.width - width)
    anchors.verticalCenter: parent.verticalCenter
    width: 12
    height: 12
    radius: 6
    color: Theme.barText
  }

  MouseArea {
    anchors.fill: parent
    function at(x) { return Math.max(0, Math.min(1, (x - 6) / (root.width - 12))) }
    onPressed: function(mouse) { root.moved(at(mouse.x)) }
    onPositionChanged: function(mouse) { if (pressed && root.live) root.moved(at(mouse.x)) }
    onReleased: function(mouse) { if (!root.live) root.moved(at(mouse.x)) }
    onWheel: function(wheel) { root.moved(Math.max(0, Math.min(1, root.value + (wheel.angleDelta.y > 0 ? 0.05 : -0.05)))) }
  }
}
