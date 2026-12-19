import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Wayland

Scope {
  id: root
  property var notices: []

  function plain(text) {
    return text.replace(/<[^>]*>/g, "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\n/g, "<br>")
  }

  function prune() {
    var now = Date.now()
    var kept = notices.filter(n => n.until > now)
    notices = kept
    if (kept.length === 0) return
    expire.interval = Math.max(1, Math.min.apply(null, kept.map(n => n.until)) - now)
    expire.restart()
  }

  Timer {
    id: expire
    onTriggered: root.prune()
  }

  NotificationServer {
    bodySupported: true
    onNotification: function(notification) {
      var title = notification.summary || notification.appName
      var body = notification.body
      var shown = Math.min(15000, 4000 + 60 * (title.length + body.length))
      root.notices = root.notices.concat([{ title: title, body: body, until: Date.now() + shown }]).slice(-4)
      root.prune()
    }
  }

  PanelWindow {
    visible: root.notices.length > 0
    screen: {
      var monitor = Hyprland.focusedMonitor
      var screens = Quickshell.screens
      for (var i = 0; i < screens.length; i++) if (monitor && screens[i].name === monitor.name) return screens[i]
      return screens.length > 0 ? screens[0] : null
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-notices"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors.top: true
    margins.top: Theme.barHeight + 14
    implicitWidth: Math.min(900, (screen ? screen.width : 1200) - 80)
    implicitHeight: Math.ceil(20 * 15 * 1.35) + 2 * Theme.pad + 4
    mask: Region {}

    Rectangle {
      id: box
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(parent.width, full.implicitWidth + 2 * Theme.pad)
      height: Math.min(full.implicitHeight, parent.height - 2 * Theme.pad) + 2 * Theme.pad
      Behavior on width { Ease {} }
      Behavior on height { Ease {} }
      radius: Theme.radius * 2
      color: Theme.panelBackground
      opacity: 0.94
      clip: true

      Text {
        id: full
        x: Theme.pad
        y: Theme.pad
        width: Math.min(implicitWidth, box.parent.width - 2 * Theme.pad)
        textFormat: Text.StyledText
        text: root.notices.map(n => root.plain(n.title)
          + (n.body !== "" ? " <font color=\"" + Theme.dimText + "\">" + root.plain(n.body) + "</font>" : "")).join("<br>")
        color: Theme.barText
        font.family: Theme.textFont
        font.pixelSize: 15
        lineHeight: 1.35
        lineHeightMode: Text.ProportionalHeight
        wrapMode: Text.Wrap
      }
    }
  }
}
