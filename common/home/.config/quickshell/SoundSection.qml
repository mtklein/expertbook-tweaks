import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Column {
  id: root
  property bool active: false
  property string testing: ""
  width: parent ? parent.width : 0

  Process {
    id: check
    onExited: root.testing = ""
  }

  Repeater {
    model: Sound.outputs
    Item {
      id: output
      required property var modelData
      width: root.width
      height: Theme.rowHeight
      BarIcon {
        id: speaker
        height: parent.height
        text: output.modelData.audio.muted ? "󰝟" : "󰕾"
        opacity: output.modelData.audio.muted ? 0.45 : 1
        MouseArea {
          anchors.fill: parent
          onClicked: Sound.toggleMuted()
        }
      }
      BarText {
        id: speakerName
        anchors.left: speaker.right
        anchors.verticalCenter: parent.verticalCenter
        width: 120
        elide: Text.ElideRight
        text: Sound.title(output.modelData)
      }
      Slider {
        anchors.left: speakerName.right
        anchors.right: speakerLevel.left
        anchors.rightMargin: 8
        value: output.modelData.audio.volume
        onMoved: function(v) {
          Sound.setMuted(false)
          output.modelData.audio.volume = v
        }
      }
      BarText {
        id: speakerLevel
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 34
        horizontalAlignment: Text.AlignRight
        color: Theme.dimText
        text: Math.round(output.modelData.audio.volume * 100) + "%"
      }
    }
  }

  Repeater {
    model: Sound.inputs
    Item {
      id: input
      required property var modelData
      readonly property bool chosen: Pipewire.defaultAudioSource === modelData
      readonly property bool busy: root.testing === modelData.name
      width: root.width
      height: Theme.rowHeight

      PwNodePeakMonitor {
        id: meter
        node: input.modelData
        enabled: root.active
      }

      BarIcon {
        id: mic
        height: parent.height
        text: input.modelData.audio.muted ? "󰍭" : "󰍬"
        opacity: input.modelData.audio.muted ? 0.45 : 1
        MouseArea {
          anchors.fill: parent
          onClicked: input.modelData.audio.muted = !input.modelData.audio.muted
        }
      }
      BarText {
        id: micName
        anchors.left: mic.right
        anchors.verticalCenter: parent.verticalCenter
        width: 120
        elide: Text.ElideRight
        text: Sound.title(input.modelData)
        color: input.chosen ? Theme.selected : Theme.barText
        MouseArea {
          anchors.fill: parent
          onClicked: Pipewire.preferredDefaultAudioSource = input.modelData
        }
      }
      Rectangle {
        anchors.left: micName.right
        anchors.right: test.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        height: 4
        radius: 2
        color: Theme.hover
        Rectangle {
          width: Math.max(0, Math.min(1, Math.sqrt(meter.peak || 0))) * parent.width
          height: parent.height
          radius: 2
          color: input.chosen ? Theme.selected : Theme.dimText
        }
      }
      BarText {
        id: test
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        width: 34
        horizontalAlignment: Text.AlignRight
        color: input.busy ? Theme.selected : Theme.dimText
        text: input.busy ? "…" : "test"
        MouseArea {
          anchors.fill: parent
          onClicked: {
            if (root.testing !== "") return
            root.testing = input.modelData.name
            check.command = ["mic-check", input.modelData.name]
            check.running = true
          }
        }
      }
    }
  }
}
