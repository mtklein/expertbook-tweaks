import QtQuick

Item {
  id: root
  property real value: 0
  property bool live: true
  property int notches: 0
  property real drag: -1
  readonly property real shown: drag >= 0 ? drag : value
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
      width: Math.max(0, Math.min(1, root.shown)) * parent.width
      height: parent.height
      radius: 2
      color: Theme.selected
    }
  }

  Repeater {
    model: root.notches
    Rectangle {
      required property int index
      x: 6 + index / Math.max(1, root.notches - 1) * (root.width - 12) - 1
      anchors.verticalCenter: parent.verticalCenter
      width: 2
      height: 8
      radius: 1
      color: Theme.dimText
    }
  }

  Rectangle {
    x: Math.max(0, Math.min(1, root.shown)) * (root.width - width)
    anchors.verticalCenter: parent.verticalCenter
    width: 12
    height: 12
    radius: 6
    color: Theme.barText
  }

  MouseArea {
    anchors.fill: parent
    function at(x) { return Math.max(0, Math.min(1, (x - 6) / (root.width - 12))) }
    function snap(v) { return root.notches > 1 ? Math.round(v * (root.notches - 1)) / (root.notches - 1) : v }
    onPressed: function(mouse) {
      if (root.live) root.moved(at(mouse.x))
      else root.drag = snap(at(mouse.x))
    }
    onPositionChanged: function(mouse) {
      if (!pressed) return
      if (root.live) root.moved(at(mouse.x))
      else root.drag = snap(at(mouse.x))
    }
    onReleased: function(mouse) {
      if (root.live) return
      var v = root.drag
      root.drag = -1
      root.moved(v)
    }
    onCanceled: root.drag = -1
    onWheel: function(wheel) { root.moved(Math.max(0, Math.min(1, root.value + (wheel.angleDelta.y > 0 ? 0.05 : -0.05)))) }
  }
}
