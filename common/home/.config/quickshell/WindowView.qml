import QtQuick
import QtQuick.Effects
import Quickshell.Wayland

Item {
  id: root
  property var toplevel: null
  property url picture: ""
  property bool live: true
  readonly property real radius: 6
  property real focused: 0
  readonly property bool hasContent: picture != "" || copy.hasContent
  readonly property alias copy: copy

  RectangularShadow {
    anchors.fill: parent
    visible: root.hasContent
    offset.y: 6
    blur: 11
    spread: 10
    radius: root.radius
    color: Qt.rgba(0, 0, 0, (0x28 + (0x55 - 0x28) * root.focused) / 255)
  }

  ScreencopyView {
    id: copy
    anchors.fill: parent
    captureSource: root.picture == "" ? root.toplevel : null
    live: root.live
    visible: false
    layer.enabled: true
  }

  Image {
    id: still
    anchors.fill: parent
    source: root.picture
    smooth: true
    mipmap: true
    visible: false
    layer.enabled: true
  }

  Rectangle {
    id: shape
    anchors.fill: parent
    radius: root.radius
    visible: false
    layer.enabled: true
  }

  MultiEffect {
    anchors.fill: parent
    source: root.picture == "" ? copy : still
    maskEnabled: true
    maskSource: shape
    maskThresholdMin: 0.5
    maskSpreadAtMin: 1
  }
}
