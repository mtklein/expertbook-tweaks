import QtQuick

Rectangle {
  id: root
  property string icon: ""
  property string label: ""
  property string note: ""
  property bool strong: false
  property bool noteItalic: false
  property string status: ""
  property bool clickable: true
  property string fold: ""
  property Component aside: null
  signal folded()
  signal clicked()
  signal rightClicked()

  width: parent ? parent.width : 0
  height: Theme.rowHeight
  radius: 4
  color: clickable && area.containsMouse ? Theme.hover : "transparent"

  BarIcon {
    id: glyph
    anchors.verticalCenter: parent.verticalCenter
    text: root.icon
    visible: root.icon !== ""
    color: root.status === "on" ? Theme.selected : (root.status === "off" ? Theme.dimText : Theme.barText)
  }

  BarText {
    id: labelText
    anchors.left: parent.left
    anchors.leftMargin: root.icon !== "" ? Theme.slot + 2 : 8
    anchors.right: noteText.left
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    text: root.label
    color: root.strong ? Theme.selected : Theme.barText
    elide: Text.ElideRight
  }

  Loader {
    sourceComponent: root.aside
    visible: item !== null && labelText.x + labelText.contentWidth + 10 + item.width + 6 <= noteText.x
    anchors.left: labelText.left
    anchors.leftMargin: labelText.contentWidth + 10
    anchors.verticalCenter: parent.verticalCenter
  }

  BarText {
    id: noteText
    anchors.right: parent.right
    anchors.rightMargin: root.fold !== "" ? 26 : 8
    anchors.verticalCenter: parent.verticalCenter
    text: root.note
    width: Math.min(implicitWidth, root.width - anchors.rightMargin - (root.icon !== "" ? Theme.slot + 2 : 8) - (root.label !== "" ? 60 : 0))
    elide: Text.ElideRight
    horizontalAlignment: Text.AlignRight
    color: Theme.dimText
    font.italic: root.noteItalic
  }

  BarIcon {
    visible: root.fold !== ""
    anchors.right: parent.right
    height: parent.height
    width: 26
    z: 1
    color: Theme.dimText
    text: root.fold === "open" ? "󰅃" : "󰅀"
    MouseArea {
      anchors.fill: parent
      onClicked: root.folded()
    }
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    enabled: root.clickable
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onClicked: function(mouse) {
      if (mouse.button === Qt.RightButton) root.rightClicked()
      else root.clicked()
    }
  }
}
