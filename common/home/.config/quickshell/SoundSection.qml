import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Column {
  id: root
  property bool active: false
  property string testing: ""
  property bool appsOpen: false
  readonly property bool hasApps: Sound.apps.length > 0
  readonly property bool named: groups.length > 1
  readonly property bool oneMic: Sound.inputs.length <= 1
  readonly property bool glyphs: groups.every(function(g) { return g.glyph !== "" })
  readonly property int nameWidth: !named ? 0 : (glyphs ? Theme.slot + 4 : 150)
  readonly property var groups: {
    var order = []
    var found = {}
    function slot(node) {
      var name = Sound.title(node)
      if (!found[name]) {
        found[name] = { name: name, glyph: /^bluez_/.test(String(node.name)) ? "󰋋" : Sound.glyph(name), output: null, input: null }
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
      required property int index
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
          visible: root.named && group.modelData.glyph === ""
          x: 8
          anchors.verticalCenter: parent.verticalCenter
          width: root.nameWidth - 8
          elide: Text.ElideRight
          text: group.modelData.name
        }
        BarIcon {
          visible: root.named && group.modelData.glyph !== ""
          x: 4
          height: parent.height
          text: group.modelData.glyph
        }
        BarIcon {
          id: speaker
          x: root.nameWidth
          height: parent.height
          readonly property bool worn: Sound.isHeadphones(group.output)
          text: group.output && group.output.audio.muted ? (worn ? "󰟎" : "󰝟") : (worn ? "󰋋" : "󰕾")
          color: group.output && group.output.audio.muted ? Theme.dimText : Theme.selected
          Tap { onClicked: Sound.toggleMuted() }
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
          anchors.right: chevron.left
          anchors.verticalCenter: parent.verticalCenter
          width: 58
          horizontalAlignment: Text.AlignRight
          color: Theme.dimText
          text: group.output ? Math.round(group.output.audio.volume * 100) + "%" : ""
        }
        BarIcon {
          id: chevron
          anchors.right: parent.right
          height: parent.height
          width: 26
          color: Theme.dimText
          text: !root.hasApps || group.index !== 0 ? "" : (root.appsOpen ? "󰅃" : "󰅀")
          Tap {
            enabled: root.hasApps && group.index === 0
            onClicked: root.appsOpen = !root.appsOpen
          }
        }
      }

      Item {
        visible: group.index === 0 && group.output !== null
        width: parent.width
        height: root.appsOpen ? Sound.apps.length * Theme.rowHeight : 0
        clip: true
        Behavior on height { Ease {} }
        Column {
          width: parent.width
          Repeater {
            model: Sound.apps
            Item {
              id: app
              required property var modelData
              readonly property var first: modelData.nodes[0]
              readonly property real volume: first && first.audio ? first.audio.volume : 0
              readonly property bool muted: !!(first && first.audio && first.audio.muted)
              width: parent.width
              height: Theme.rowHeight
              BarText {
                id: appName
                x: root.nameWidth + 8
                anchors.verticalCenter: parent.verticalCenter
                width: 96
                elide: Text.ElideRight
                color: app.muted ? Theme.dimText : Theme.barText
                text: app.modelData.name
                Tap {
                  grow: 4
                  onClicked: {
                    var to = !app.muted
                    for (var i = 0; i < app.modelData.nodes.length; i++) app.modelData.nodes[i].audio.muted = to
                  }
                }
              }
              Slider {
                anchors.left: appName.right
                anchors.right: appLevel.left
                anchors.rightMargin: 8
                value: app.volume
                onMoved: function(v) {
                  for (var i = 0; i < app.modelData.nodes.length; i++) {
                    app.modelData.nodes[i].audio.muted = false
                    app.modelData.nodes[i].audio.volume = v
                  }
                }
              }
              BarText {
                id: appLevel
                anchors.right: parent.right
                anchors.rightMargin: 26
                anchors.verticalCenter: parent.verticalCenter
                width: 58
                horizontalAlignment: Text.AlignRight
                color: Theme.dimText
                text: app.muted ? "off" : Math.round(app.volume * 100) + "%"
              }
            }
          }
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
          visible: root.named && group.output === null && group.modelData.glyph === ""
          x: 8
          anchors.verticalCenter: parent.verticalCenter
          width: root.nameWidth - 8
          elide: Text.ElideRight
          text: group.modelData.name
        }
        BarIcon {
          visible: root.named && group.output === null && group.modelData.glyph !== ""
          x: 4
          height: parent.height
          text: group.modelData.glyph
        }
        BarIcon {
          id: mic
          x: root.oneMic ? 0 : root.nameWidth
          height: parent.height
          text: group.input && group.input.audio.muted ? "󰍭" : "󰍬"
          color: group.input && group.input.audio.muted ? Theme.dimText : (group.chosen || root.oneMic ? Theme.selected : Theme.barText)
          Tap {
            enabled: !root.oneMic
            onClicked: group.input.audio.muted = !group.input.audio.muted
          }
        }
        BarText {
          visible: root.oneMic
          anchors.right: parent.right
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          color: Theme.dimText
          text: group.input && group.input.audio.muted ? "muted" : "on"
        }
        Tap {
          visible: root.oneMic
          onClicked: group.input.audio.muted = !group.input.audio.muted
        }
        Item {
          visible: !root.oneMic
          anchors.left: mic.right
          anchors.right: test.left
          anchors.rightMargin: 50
          height: parent.height
          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 4
            radius: 2
            color: Theme.hover
            Rectangle {
              width: Math.max(0, Math.min(1, Math.pow(meter.peak || 0, 0.602))) * parent.width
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
          Tap {
            grow: 4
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
}
