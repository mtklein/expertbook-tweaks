import QtQuick
import Quickshell
import Quickshell.Wayland

Variants {
  id: root
  signal menu()
  model: Quickshell.screens

  PanelWindow {
    required property var modelData
    screen: modelData
    anchors {
      left: true
      right: true
      top: true
      bottom: true
    }
    color: "#000000"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "shell-wallpaper"

    Image {
      anchors.fill: parent
      source: /^eDP/.test(modelData.name) ? Theme.wallpaper : Theme.wallpaperSecond
      fillMode: Image.PreserveAspectCrop
      smooth: false
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.RightButton
      onClicked: root.menu()
    }
  }
}
