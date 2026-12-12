import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  property bool shelfOpen: false
  property var incoming: null
  property bool passing: false
  property bool overviewOpen: false
  property var windows: []
  readonly property var toplevels: ToplevelManager.toplevels
  readonly property string shelf: "special:shelf"
  Component.onCompleted: Hyprland.refreshToplevels()

  function address(t) {
    var a = String(t.address)
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }

  property string after: ""

  function load(then) {
    after = then
    clients.running = true
  }

  Process {
    id: clients
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(String(text)) } catch (e) { data = [] }
        var tops = {}
        var all = Hyprland.toplevels.values
        for (var i = 0; i < all.length; i++) if (all[i].wayland) tops[root.address(all[i])] = all[i].wayland
        var list = []
        for (var j = 0; j < data.length; j++) {
          var c = data[j]
          var ws = c.workspace || {}
          var onShelf = ws.name === root.shelf
          if (!tops[c.address] || !c.mapped || (!onShelf && !(ws.id > 0))) continue
          list.push({ top: tops[c.address], address: c.address, title: String(c.title || c.class || ""), shelved: onShelf,
                      workspace: ws.id, w: Math.max(1, c.size[0]), h: Math.max(1, c.size[1]), seen: c.focusHistoryID,
                      x: c.at[0], y: c.at[1], monitor: c.monitor })
        }
        list.sort(function(a, b) { return a.workspace - b.workspace || a.seen - b.seen })
        root.windows = list
        var then = root.after
        root.after = ""
        if (then === "shelf") root.showShelf()
        else if (then === "overview") root.showOverview()
        else if (then === "minimize") root.fly()
        else if (then === "landed") root.land()
        else root.settle()
      }
    }
  }

  function shelved() { return windows.filter(function(w) { return w.shelved }) }

  function bring(w) {
    shelfOpen = false
    overviewOpen = false
    Quickshell.execDetached(["hyprctl", "eval", "shelf_bring('" + w.address + "')"])
  }

  function screen() {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name) : ""
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) if (String(screens[i].name) === name) return screens[i]
    return screens.length > 0 ? screens[0] : null
  }

  property var here: null

  function openShelf() { load("shelf") }
  function openOverview() { load("overview") }

  function showShelf() {
    if (shelved().length === 0) return
    overviewOpen = false
    here = screen()
    shelfOpen = true
  }

  function showOverview() {
    if (windows.length === 0) return
    shelfOpen = false
    here = screen()
    overviewOpen = true
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || String(event.name) !== "custom") return
      var data = String(event.data)
      if (data.indexOf("shelf ") !== 0) return
      var what = data.slice(6)
      if (what === "right") {
        if (root.shelfOpen) root.shelfOpen = false
        else if (!root.overviewOpen && !flight.visible) root.load("minimize")
      } else if (what === "left") {
        if (!root.overviewOpen) root.openShelf()
      } else if (what === "up") {
        if (!root.overviewOpen) root.openOverview()
      } else if (what === "down") {
        root.closeOverview(null)
      } else if (what === "changed") {
        if (root.shelfOpen || root.overviewOpen) {
          refresh.restart()
        }
      }
    }
  }

  Timer {
    id: refresh
    interval: 100
    onTriggered: root.load("")
  }

  function settle() {
    if (shelfOpen && !incoming && shelved().length === 0) shelfOpen = false
    if (overviewOpen && windows.length === 0) closeOverview(null)
  }

  readonly property int shelfWidth: 216
  readonly property int shelfMargin: 22
  readonly property int shelfGap: 12

  function slotHeight(w) { return Math.min(200, (shelfWidth - 24) * w.h / w.w + 44) }

  function screenOf(monitorId) {
    var monitors = Hyprland.monitors.values
    var name = ""
    for (var i = 0; i < monitors.length; i++) if (monitors[i].id === monitorId) name = String(monitors[i].name)
    var screens = Quickshell.screens
    for (var j = 0; j < screens.length; j++) if (String(screens[j].name) === name) return screens[j]
    return null
  }

  function fly() {
    var w = null
    for (var i = 0; i < windows.length; i++) if (!windows[i].shelved && windows[i].seen === 0) w = windows[i]
    if (!w) return
    var where = screenOf(w.monitor)
    if (!where) {
      Quickshell.execDetached(["hyprctl", "eval", "shelf_minimize()"])
      return
    }
    var stack = shelved().concat([w])
    var total = shelfGap * (stack.length - 1)
    for (var k = 0; k < stack.length; k++) total += slotHeight(stack[k])
    var top = (where.height - total) / 2 + total - slotHeight(w)
    var box = slotHeight(w)
    var fit = Math.min((shelfWidth - 24) / w.w, (box - 44) / w.h)
    flight.from = Qt.rect(w.x - where.x, w.y - where.y, w.w, w.h)
    flight.to = Qt.rect(where.width - shelfMargin - shelfWidth + (shelfWidth - w.w * fit) / 2, top + box - 20 - w.h * fit, w.w * fit, w.h * fit)
    flight.win = w
    flight.screen = where
    linger.stop()
    incoming = { top: w.top, address: w.address, title: w.title, shelved: true, w: w.w, h: w.h, blank: true }
    here = where
    if (!shelfOpen) {
      passing = true
      shelfOpen = true
    }
    flight.visible = true
    sent.restart()
  }

  function sendAway() {
    if (!flight.win || flight.gone) return
    flight.gone = true
    Quickshell.execDetached(["hyprctl", "eval", "shelf_send('" + flight.win.address + "')"])
    shrink.restart()
  }

  Timer {
    id: sent
    interval: 300
    onTriggered: root.sendAway()
  }

  PanelWindow {
    id: flight
    property var win: null
    property rect from: Qt.rect(0, 0, 1, 1)
    property rect to: Qt.rect(0, 0, 1, 1)
    property real t: 0
    property bool gone: false
    property url picture: ""
    visible: false
    color: "transparent"
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-flight"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    onVisibleChanged: if (!visible) { t = 0; gone = false; win = null; picture = "" }

    ScreencopyView {
      id: snapshot
      x: flight.from.x
      y: flight.from.y
      width: flight.from.width
      height: flight.from.height
      captureSource: flight.win ? flight.win.top : null
      live: false
      visible: flight.picture == ""
      onHasContentChanged: if (hasContent) grabToImage(function(result) {
        flight.picture = result.url
        root.sendAway()
      })
    }

    Image {
      source: flight.picture
      visible: flight.picture != ""
      x: flight.from.x + (flight.to.x - flight.from.x) * flight.t
      y: flight.from.y + (flight.to.y - flight.from.y) * flight.t
      width: flight.from.width + (flight.to.width - flight.from.width) * flight.t
      height: flight.from.height + (flight.to.height - flight.from.height) * flight.t
      smooth: true
      mipmap: true
      opacity: flight.t < 0.8 ? 1 : (1 - flight.t) * 5
    }

    NumberAnimation {
      id: shrink
      target: flight
      property: "t"
      from: 0
      to: 1
      duration: 350
      easing.type: Easing.InOutCubic
      onFinished: {
        flight.visible = false
        root.load("landed")
      }
    }
  }

  function land() {
    incoming = null
    if (passing) linger.restart()
    settle()
  }

  Timer {
    id: linger
    interval: 700
    onTriggered: {
      if (root.passing) root.shelfOpen = false
      root.passing = false
    }
  }

  onShelfOpenChanged: if (!shelfOpen) passing = false

  IpcHandler {
    target: "shelf"
    function shelf(): void { root.shelfOpen ? root.shelfOpen = false : root.openShelf() }
    function overview(): void { root.overviewOpen ? root.closeOverview(null) : root.openOverview() }
    function minimize(): void { root.load("minimize") }
  }

  component Thumb: Item {
    id: thumb
    required property var win
    property real boxWidth: 200
    property real boxHeight: 150
    readonly property real fit: Math.min((boxWidth - 24) / win.w, (boxHeight - 44) / win.h)
    width: boxWidth
    height: boxHeight

    Rectangle {
      id: frame
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: label.top
      anchors.bottomMargin: 4
      width: thumb.win.w * thumb.fit
      height: thumb.win.h * thumb.fit
      radius: 6
      color: Theme.panelBackground
      border.width: area.containsMouse ? 2 : 0
      border.color: Theme.selected
      clip: true

      ScreencopyView {
        anchors.fill: parent
        anchors.margins: area.containsMouse ? 2 : 0
        captureSource: thumb.win.top
        visible: !thumb.win.blank
        live: true
      }
    }

    BarText {
      id: label
      anchors.bottom: parent.bottom
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(implicitWidth, thumb.boxWidth)
      height: 16
      text: thumb.win.title
      color: "#ffffff"
      font.pixelSize: 11
      elide: Text.ElideRight
    }

    MouseArea {
      id: area
      anchors.fill: frame
      hoverEnabled: true
      onClicked: root.bring(thumb.win)
    }
  }

  PanelWindow {
    id: side
    visible: root.shelfOpen && root.here !== null
    screen: root.here
    color: "transparent"
    anchors {
      top: true
      bottom: true
      right: true
    }
    implicitWidth: 260
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-shelf"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    FocusScope {
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: root.shelfOpen = false

      Rectangle {
        anchors.fill: column
        anchors.margins: -12
        radius: Theme.radius
        color: Qt.rgba(0, 0, 0, 0.55)
      }

      Column {
        id: column
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        anchors.rightMargin: 22
        spacing: 12
        Repeater {
          model: root.shelfOpen ? root.shelved().filter(function(w) { return !root.incoming || w.address !== root.incoming.address }).concat(root.incoming ? [root.incoming] : []) : []
          Thumb {
            required property var modelData
            win: modelData
            boxWidth: 216
            boxHeight: Math.min(200, 192 * modelData.h / modelData.w + 44)
          }
        }
      }
    }
  }

  property int destination: 0
  property var chosen: null
  property bool closing: false

  function closeOverview(win) {
    if (!overviewOpen || closing) return
    closing = true
    chosen = win
    destination = win && !win.shelved ? win.workspace : currentWorkspace()
    reveal.stop()
    unfold.from = overview.t
    unfold.to = 0
    unfold.restart()
  }

  function currentWorkspace() {
    var monitor = Hyprland.focusedMonitor
    return monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : 0
  }

  function finishOverview() {
    if (chosen) Quickshell.execDetached(["hyprctl", "eval", "shelf_bring('" + chosen.address + "'); shelf_veil(false)"])
    else Quickshell.execDetached(["hyprctl", "eval", "shelf_veil(false)"])
    hide.restart()
  }

  Timer {
    id: hide
    interval: 80
    onTriggered: {
      root.overviewOpen = false
      root.closing = false
      root.chosen = null
      overview.t = 0
    }
  }

  Timer {
    id: reveal
    interval: 60
    onTriggered: {
      Quickshell.execDetached(["hyprctl", "eval", "shelf_veil(true)"])
      unfold.from = 0
      unfold.to = 1
      unfold.restart()
    }
  }

  NumberAnimation {
    id: unfold
    target: overview
    property: "t"
    duration: 280
    easing.type: Easing.InOutCubic
    onFinished: if (root.closing) root.finishOverview()
  }

  onOverviewOpenChanged: if (overviewOpen) {
    destination = currentWorkspace()
    overview.t = 0
    reveal.restart()
  }

  PanelWindow {
    id: overview
    property real t: 0
    visible: root.overviewOpen && root.here !== null
    screen: root.here
    color: Qt.rgba(0, 0, 0, 0.35 * t)
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "shell-overview"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property int count: root.windows.length
    readonly property real margin: 60
    readonly property real areaWidth: width - 2 * margin
    readonly property real areaHeight: height - 2 * margin
    readonly property int cols: {
      var best = 1, bestSize = 0
      for (var c = 1; c <= Math.max(1, count); c++) {
        var r = Math.ceil(count / c)
        var size = Math.min(areaWidth / c, areaHeight / r * 1.6)
        if (size > bestSize) { bestSize = size; best = c }
      }
      return best
    }
    readonly property int rows: Math.max(1, Math.ceil(count / cols))
    readonly property real cellWidth: areaWidth / cols
    readonly property real cellHeight: areaHeight / rows
    readonly property int monitorId: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.id : -1

    MouseArea {
      anchors.fill: parent
      onClicked: root.closeOverview(null)
    }

    FocusScope {
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: root.closeOverview(null)

      Repeater {
        model: root.overviewOpen ? root.windows : []
        Item {
          id: card
          required property var modelData
          required property int index
          readonly property var win: modelData
          readonly property int row: Math.floor(index / overview.cols)
          readonly property int inRow: Math.min(overview.cols, overview.count - row * overview.cols)
          readonly property real cellX: overview.margin + (overview.areaWidth - inRow * overview.cellWidth) / 2 + (index % overview.cols) * overview.cellWidth
          readonly property real cellY: overview.margin + row * overview.cellHeight
          readonly property real fit: Math.min((overview.cellWidth - 32) / win.w, (overview.cellHeight - 48) / win.h, 1)
          readonly property real gridW: win.w * fit
          readonly property real gridH: win.h * fit
          readonly property real gridX: cellX + (overview.cellWidth - gridW) / 2
          readonly property real gridY: cellY + (overview.cellHeight - 24 - gridH) / 2
          readonly property bool home: !win.shelved && win.workspace === root.destination && win.monitor === overview.monitorId && root.here
          readonly property real homeX: home ? win.x - root.here.x : gridX
          readonly property real homeY: home ? win.y - root.here.y : gridY
          readonly property real homeW: home ? win.w : gridW
          readonly property real homeH: home ? win.h : gridH
          readonly property real t: overview.t

          Rectangle {
            id: frame
            x: card.homeX + (card.gridX - card.homeX) * card.t
            y: card.homeY + (card.gridY - card.homeY) * card.t
            width: card.homeW + (card.gridW - card.homeW) * card.t
            height: card.homeH + (card.gridH - card.homeH) * card.t
            opacity: card.home ? 1 : card.t
            radius: 6 * card.t
            color: "transparent"
            border.width: area.containsMouse ? 2 : 0
            border.color: Theme.selected

            ScreencopyView {
              anchors.fill: parent
              captureSource: card.win.top
              live: true
            }

            MouseArea {
              id: area
              anchors.fill: parent
              hoverEnabled: true
              onClicked: root.closeOverview(card.win)
            }
          }

          BarText {
            x: card.gridX + (card.gridW - width) / 2
            y: card.gridY + card.gridH + 6
            width: Math.min(implicitWidth, overview.cellWidth - 16)
            height: 16
            text: card.win.title
            color: "#ffffff"
            font.pixelSize: 11
            elide: Text.ElideRight
            opacity: card.t
          }
        }
      }
    }
  }
}
