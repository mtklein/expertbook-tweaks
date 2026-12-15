import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Column {
  id: root
  property bool active: false
  property string testing: ""
  readonly property bool named: groups.length > 1
  readonly property bool oneMic: Sound.inputs.length <= 1
  readonly property int nameWidth: named ? 150 : 4
  readonly property var groups: {
    var order = []
    var found = {}
    function slot(node) {
      var name = Sound.title(node)
      if (!found[name]) {
        found[name] = { name: name, output: null, input: null }
        order.push(found[name])
      }
      return found[name]
    }
    for (var i = 0; i < Sound.outputs.length; i++) slot(Sound.outputs[i]).output = Sound.outputs[i]
    for (var j = 0; j < Sound.inputs.length; j++) slot(Sound.inputs[j]).input = Sound.inputs[j]
    return order
  }
  width: parent ? parent.width : 0

  Process {
    id: check
    onExited: root.testing = ""
  }

  Repeater {
    model: root.groups
    Column {
      id: group
      required property var modelData
      readonly property var output: modelData.output
      readonly property var input: modelData.input
      readonly property bool chosen: input !== null && Sound.isChosen(input)
      readonly property bool busy: input !== null && root.testing === input.name
      width: root.width

      Item {
        visible: group.output !== null
        width: parent.width
        height: Theme.rowHeight
        BarText {
          visible: root.named
          x: 8
          anchors.verticalCenter: parent.verticalCenter
          width: root.nameWidth - 8
          elide: Text.ElideRight
          text: group.modelData.name
        }
        BarIcon {
          id: speaker
          x: root.nameWidth
          height: parent.height
          text: group.output && group.output.audio.muted ? "󰝟" : "󰕾"
          opacity: group.output && group.output.audio.muted ? 0.45 : 1
          MouseArea {
            anchors.fill: parent
            onClicked: Sound.toggleMuted()
          }
        }
        Slider {
          anchors.left: speaker.right
          anchors.right: level.left
          anchors.rightMargin: 8
          value: group.output ? group.output.audio.volume : 0
          onMoved: function(v) {
            Sound.setMuted(false)
            group.output.audio.volume = v
          }
        }
        BarText {
          id: level
          anchors.right: parent.right
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          width: 34
          horizontalAlignment: Text.AlignRight
          color: Theme.dimText
          text: group.output ? Math.round(group.output.audio.volume * 100) + "%" : ""
        }
      }

      Item {
        visible: group.input !== null
        width: parent.width
        height: Theme.rowHeight

        PwNodePeakMonitor {
          id: meter
          node: group.input
          enabled: root.active && group.input !== null && !root.oneMic
        }

        BarText {
          visible: root.named && group.output === null
          x: 8
          anchors.verticalCenter: parent.verticalCenter
          width: root.nameWidth - 8
          elide: Text.ElideRight
          text: group.modelData.name
        }
        BarIcon {
          id: mic
          x: root.oneMic ? 0 : root.nameWidth
          height: parent.height
          text: group.input && group.input.audio.muted ? "󰍭" : "󰍬"
          color: group.chosen ? Theme.selected : Theme.barText
          opacity: group.input && group.input.audio.muted ? 0.45 : 1
          MouseArea {
            anchors.fill: parent
            onClicked: group.input.audio.muted = !group.input.audio.muted
          }
        }
        BarText {
          visible: root.oneMic
          anchors.left: parent.left
          anchors.leftMargin: Theme.slot + 2
          anchors.verticalCenter: parent.verticalCenter
          text: "Microphone"
        }
        BarText {
          visible: root.oneMic
          anchors.right: parent.right
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          color: Theme.dimText
          text: group.input && group.input.audio.muted ? "muted" : "on"
        }
        MouseArea {
          visible: root.oneMic
          anchors.fill: parent
          onClicked: group.input.audio.muted = !group.input.audio.muted
        }
        Item {
          visible: !root.oneMic
          anchors.left: mic.right
          anchors.right: test.left
          anchors.rightMargin: 8
          height: parent.height
          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 4
            radius: 2
            color: Theme.hover
            Rectangle {
              width: Math.max(0, Math.min(1, Math.sqrt(meter.peak || 0))) * parent.width
              height: parent.height
              radius: 2
              color: group.chosen ? Theme.selected : Theme.dimText
            }
          }
          MouseArea {
            anchors.fill: parent
            onClicked: Quickshell.execDetached(["mic-mode", "use", String(group.input.name)])
          }
        }
        BarText {
          id: test
          visible: !root.oneMic
          anchors.right: parent.right
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          width: 34
          horizontalAlignment: Text.AlignRight
          color: group.busy ? Theme.selected : Theme.dimText
          text: group.busy ? "…" : "test"
          MouseArea {
            anchors.fill: parent
            onClicked: {
              if (root.testing !== "") return
              root.testing = group.input.name
              check.command = ["mic-check", group.input.name]
              check.running = true
            }
          }
        }
      }
    }
  }

  PanelRow {
    icon: "󰗋"
    label: "Wake word"
    strong: Sound.wakeWord
    note: Sound.wakeWord ? "on" : "off"
    onClicked: Quickshell.execDetached(["wake-word", "toggle"])
  }
  PanelRow {
    visible: Sound.wakeWord
    icon: "󰍩"
    label: "Reply without it"
    strong: Sound.replies !== "off"
    note: ({ always: "after anything said", done: "after the last word", off: "off" })[Sound.replies] || ""
    onClicked: Quickshell.execDetached(["wake-word", "replies"])
  }
}
