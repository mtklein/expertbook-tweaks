import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  property var windows: []
  readonly property var toplevels: ToplevelManager.toplevels
  readonly property string shelf: "special:shelf"
  Component.onCompleted: Hyprland.refreshToplevels()

  property bool shelfOpen: false
  property real shelfT: 0
  property bool overviewOpen: false
  property var here: null
  property int shelfShown: 0
  property int shelfCount: 0
  readonly property bool shelfPrimed: shelfShown >= shelfCount
  property int overviewShown: 0
  property bool overviewPrimed: false

  property var incoming: null
  property bool passing: false
  property bool arrived: false
  property bool incomingReady: false

  property string mode: ""
  property real p: 0
  property bool ready: false
  property bool fingers: false
  property bool released: false
  property real total: 0
  property var samples: []
  property bool catching: false

  function catchUp() {
    catching = true
    caught.restart()
  }

  Timer {
    id: caught
    interval: 140
    onTriggered: root.catching = false
  }
  readonly property real reach: 280

  function address(t) {
    var a = String(t.address)
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }

  function hypr(code) { Quickshell.execDetached(["hyprctl", "eval", code]) }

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
        if (then === "") root.settleLists()
        else root.prepare(then)
      }
    }
  }

  function shelved() { return windows.filter(function(w) { return w.shelved }) }

  function screen() {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name) : ""
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) if (String(screens[i].name) === name) return screens[i]
    return screens.length > 0 ? screens[0] : null
  }

  function screenOf(monitorId) {
    var monitors = Hyprland.monitors.values
    var name = ""
    for (var i = 0; i < monitors.length; i++) if (monitors[i].id === monitorId) name = String(monitors[i].name)
    var screens = Quickshell.screens
    for (var j = 0; j < screens.length; j++) if (String(screens[j].name) === name) return screens[j]
    return null
  }

  function currentWorkspace() {
    var monitor = Hyprland.focusedMonitor
    return monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : 0
  }

  function busy() { return mode !== "" || clients.running }

  function start(what, byHand) {
    if (busy()) return
    mode = what
    p = 0
    ready = false
    fingers = byHand
    released = false
    total = 0
    samples = []
    if (what === "unshelf" || what === "unoverview") {
      ready = true
      apply()
      if (!byHand) settleTo(1)
    } else {
      load(what)
    }
  }

  function prepare(what) {
    if (mode !== what) return
    var ok = false
    if (what === "minimize") ok = prepareFlight()
    else if (what === "shelf") ok = prepareShelf()
    else if (what === "overview") ok = prepareOverview()
    if (!ok) {
      mode = ""
      return
    }
    ready = true
    apply()
    if (!fingers || released) settle()
  }

  function apply() {
    if (!ready) return
    if (mode === "minimize") {
      flight.t = flight.hidden ? p : 0
      if (passing) shelfT = p
    } else if (mode === "shelf") shelfT = p
    else if (mode === "unshelf") shelfT = 1 - p
    else if (mode === "overview") overview.t = overviewPrimed ? p : 0
    else if (mode === "unoverview") overview.t = 1 - p
  }

  onPChanged: apply()

  function settle() {
    if (!fingers) {
      settleTo(1)
      return
    }
    var now = Date.now()
    var v = 0
    for (var i = 0; i < samples.length; i++) {
      if (now - samples[i].at <= 80 && now - samples[i].at > 0) {
        v = (p - samples[i].p) / (now - samples[i].at)
        break
      }
    }
    settleTo(p + v * 200 > 0.5 ? 1 : 0)
  }

  function settleTo(target) {
    glide.stop()
    glide.from = p
    glide.to = target
    glide.duration = fingers ? Math.max(120, 320 * Math.abs(target - p)) : 320
    glide.easing.type = fingers ? Easing.OutCubic : Easing.InOutCubic
    glide.restart()
  }

  NumberAnimation {
    id: glide
    target: root
    property: "p"
    onFinished: root.complete(root.p >= 1)
  }

  function complete(done) {
    var was = mode
    mode = ""
    fingers = false
    if (was === "minimize") {
      if (done) {
        flight.gone = true
        hypr("shelf_send('" + flight.win.address + "')")
        if (incomingReady) land()
      } else {
        hypr("shelf_hide('" + flight.win.address + "', false)")
        flight.visible = false
        incoming = null
        if (passing) shelfOpen = false
      }
    } else if (was === "shelf") {
      if (!done) shelfOpen = false
    } else if (was === "unshelf") {
      if (done) shelfOpen = false
    } else if (was === "overview") {
      if (!done) finishOverview()
    } else if (was === "unoverview") {
      if (done) finishOverview()
      else {
        chosen = null
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || String(event.name) !== "custom") return
      var data = String(event.data)
      if (data.indexOf("shelf ") !== 0) return
      var words = data.slice(6).split(" ")
      var what = words[0]
      if (what === "begin") root.begin(words[1])
      else if (what === "move") root.track(Number(words[1]))
      else if (what === "end") root.release(Number(words[1]), words[2] === "cancelled")
      else if (what === "changed" && (root.shelfOpen || root.overviewOpen) && !root.busy()) refresh.restart()
    }
  }

  property string axis: ""

  function begin(direction) {
    axis = ""
    if (busy()) return
    var horizontal = direction === "left" || direction === "right"
    var what = ""
    if (horizontal) {
      if (overviewOpen) return
      if (shelfOpen) what = direction === "right" ? "unshelf" : ""
      else what = direction === "right" ? "minimize" : "shelf"
    } else {
      if (shelfOpen) return
      if (overviewOpen) what = direction === "down" ? "unoverview" : ""
      else what = direction === "up" ? "overview" : ""
    }
    if (what === "") return
    axis = horizontal ? "x" : "y"
    sign = direction === "right" || direction === "down" ? 1 : -1
    start(what, true)
  }

  property int sign: 1

  function track(sum) {
    if (axis === "" || !fingers || released) return
    total = sum
    p = Math.max(0, Math.min(1, sign * sum / reach))
    var now = Date.now()
    var kept = samples.filter(function(s) { return now - s.at < 200 })
    kept.push({ at: now, p: p })
    samples = kept
  }

  function release(sum, cancelled) {
    if (axis === "" || !fingers || released) return
    axis = ""
    released = true
    if (cancelled) samples = []
    if (ready) settle()
  }

  Timer {
    id: refresh
    interval: 100
    onTriggered: root.load("")
  }

  function settleLists() {
    if (shelfOpen && !incoming && shelved().length === 0 && !busy()) start("unshelf", false)
    if (overviewOpen && windows.length === 0 && !busy()) closeOverview(null)
  }

  readonly property int shelfWidth: 216
  readonly property int shelfMargin: 22
  readonly property int shelfGap: 12

  function slotHeight(w) { return Math.min(180, (shelfWidth - 24) * w.h / w.w + 24) }

  function prepareFlight() {
    var w = null
    for (var i = 0; i < windows.length; i++) if (!windows[i].shelved && windows[i].seen === 0) w = windows[i]
    if (!w) return false
    var where = screenOf(w.monitor)
    if (!where) return false
    var stack = shelved().concat([w])
    var sum = shelfGap * (stack.length - 1)
    for (var k = 0; k < stack.length; k++) sum += slotHeight(stack[k])
    var box = slotHeight(w)
    var top = (where.height - sum) / 2 + sum - box
    var fit = Math.min((shelfWidth - 24) / w.w, (box - 24) / w.h)
    flight.from = Qt.rect(w.x - where.x, w.y - where.y, w.w, w.h)
    flight.to = Qt.rect(where.width - shelfMargin - shelfWidth + (shelfWidth - w.w * fit) / 2, top + (box - w.h * fit) / 2, w.w * fit, w.h * fit)
    flight.t = 0
    flight.gone = false
    flight.hidden = false
    flight.win = w
    flight.screen = where
    linger.stop()
    arrived = false
    incomingReady = false
    incoming = { top: w.top, address: w.address, title: w.title, shelved: true, w: w.w, h: w.h, incoming: true }
    here = where
    passing = !shelfOpen
    if (passing) shelfT = 0
    shelfOpen = true
    flight.visible = true
    return true
  }

  function prepareShelf() {
    if (shelved().length === 0) return false
    here = screen()
    shelfT = 0
    shelfOpen = true
    return true
  }

  function land() {
    arrived = true
    touchdown.restart()
    if (passing) linger.restart()
  }

  Timer {
    id: touchdown
    interval: 50
    onTriggered: flight.visible = false
  }

  function incomingShown() {
    incomingReady = true
    if (flight.visible && flight.gone) land()
  }

  Timer {
    id: linger
    interval: 700
    onTriggered: {
      if (root.passing && root.shelfOpen && !root.busy()) root.start("unshelf", false)
      root.passing = false
    }
  }

  onShelfOpenChanged: if (!shelfOpen) {
    passing = false
    incoming = null
    arrived = false
    incomingReady = false
    shelfT = 0
  }

  function bring(w) {
    if (shelfOpen && !busy()) start("unshelf", false)
    if (overviewOpen) {
      closeOverview(w)
      return
    }
    hypr("shelf_bring('" + w.address + "')")
  }

  PanelWindow {
    id: flight
    property var win: null
    property rect from: Qt.rect(0, 0, 1, 1)
    property rect to: Qt.rect(0, 0, 1, 1)
    property real t: 0
    Behavior on t {
      enabled: root.catching
      NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
    }
    property bool gone: false
    property bool hidden: false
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
    onVisibleChanged: if (!visible) win = null

    WindowView {
      x: flight.from.x + (flight.to.x - flight.from.x) * flight.t
      y: flight.from.y + (flight.to.y - flight.from.y) * flight.t
      width: flight.from.width + (flight.to.width - flight.from.width) * flight.t
      height: flight.from.height + (flight.to.height - flight.from.height) * flight.t
      toplevel: flight.win ? flight.win.top : null
      live: false
      onHasContentChanged: if (hasContent && flight.win && !flight.hidden) {
        root.catchUp()
        flight.hidden = true
        root.apply()
        cover.restart()
      }
    }
  }

  Timer {
    id: cover
    interval: 50
    onTriggered: if (flight.win && !flight.gone) root.hypr("shelf_hide('" + flight.win.address + "', true)")
  }

  IpcHandler {
    target: "shelf"
    function shelf(): void { root.start(root.shelfOpen ? "unshelf" : "shelf", false) }
    function overview(): void { root.overviewOpen ? root.closeOverview(null) : root.start("overview", false) }
    function minimize(): void { root.start("minimize", false) }
  }

  component Caption: Rectangle {
    id: caption
    property string text: ""
    property real maxWidth: 200
    property bool shown: false
    width: Math.min(label.implicitWidth + 16, maxWidth)
    height: 20
    radius: 10
    color: Qt.rgba(0, 0, 0, 0.6)
    opacity: shown ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 120 } }

    BarText {
      id: label
      anchors.centerIn: parent
      width: caption.width - 16
      horizontalAlignment: Text.AlignHCenter
      text: caption.text
      color: "#ffffff"
      font.pixelSize: 11
      elide: Text.ElideRight
    }
  }

  component Thumb: Item {
    id: thumb
    required property var win
    property real boxWidth: 200
    property real boxHeight: 150
    readonly property real fit: Math.min((boxWidth - 24) / win.w, (boxHeight - 24) / win.h)
    width: boxWidth
    height: boxHeight

    WindowView {
      id: frame
      anchors.centerIn: parent
      width: thumb.win.w * thumb.fit
      height: thumb.win.h * thumb.fit
      toplevel: thumb.win.top
      opacity: !thumb.win.incoming || root.arrived ? 1 : 0
      onHasContentChanged: if (hasContent) {
        root.shelfShown++
        if (thumb.win.incoming) root.incomingShown()
      }
      Component.onDestruction: if (hasContent) root.shelfShown--
    }

    MouseArea {
      id: thumbArea
      anchors.fill: frame
      hoverEnabled: true
      onClicked: root.bring(thumb.win)
    }

    Caption {
      anchors.horizontalCenter: frame.horizontalCenter
      anchors.bottom: frame.bottom
      anchors.bottomMargin: 8
      maxWidth: frame.width - 12
      text: thumb.win.title
      shown: thumbArea.containsMouse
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
      width: parent.width
      height: parent.height
      x: (1 - root.shelfT) * side.width
      opacity: root.shelfPrimed ? Math.min(1, root.shelfT * 2) : 0
      focus: true
      Keys.onEscapePressed: if (!root.busy()) root.start("unshelf", false)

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
          onCountChanged: root.shelfCount = count
          model: ScriptModel {
            objectProp: "address"
            values: root.shelfOpen ? root.shelved().filter(function(w) { return !root.incoming || w.address !== root.incoming.address }).concat(root.incoming ? [root.incoming] : []) : []
          }
          Thumb {
            required property var modelData
            win: modelData
            boxWidth: 216
            boxHeight: root.slotHeight(modelData)
          }
        }
      }
    }
  }

  property int destination: 0
  property var chosen: null

  function prepareOverview() {
    if (windows.length === 0) return false
    here = screen()
    destination = currentWorkspace()
    placeOverview()
    overview.t = 0
    overviewShown = 0
    overviewPrimed = false
    overviewOpen = true
    return true
  }

  property var slots: ({})

  function placeOverview() {
    var count = windows.length
    var areaWidth = here.width - 2 * overview.margin
    var areaHeight = here.height - 2 * overview.margin
    var cols = 1, bestSize = 0
    for (var c = 1; c <= Math.max(1, count); c++) {
      var size = Math.min(areaWidth / c, areaHeight / Math.ceil(count / c) * 1.6)
      if (size > bestSize) { bestSize = size; cols = c }
    }
    var rows = Math.max(1, Math.ceil(count / cols))
    var cellWidth = areaWidth / cols, cellHeight = areaHeight / rows
    var centers = []
    for (var i = 0; i < count; i++) {
      var row = Math.floor(i / cols)
      var inRow = Math.min(cols, count - row * cols)
      centers.push({ x: overview.margin + (areaWidth - inRow * cellWidth) / 2 + (i % cols + 0.5) * cellWidth,
                     y: overview.margin + (row + 0.5) * cellHeight })
    }
    var monitor = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.id : -1
    var pairs = []
    for (var k = 0; k < count; k++) {
      var w = windows[k]
      if (w.shelved || w.workspace !== destination || w.monitor !== monitor) continue
      var hx = w.x - here.x + w.w / 2, hy = w.y - here.y + w.h / 2
      for (var j = 0; j < count; j++) pairs.push({ win: k, cell: j, d: Math.pow(centers[j].x - hx, 2) + Math.pow(centers[j].y - hy, 2) })
    }
    pairs.sort(function(a, b) { return a.d - b.d })
    var placed = {}, taken = {}, done = {}
    for (var m = 0; m < pairs.length; m++) {
      var pr = pairs[m]
      if (done[pr.win] || taken[pr.cell]) continue
      done[pr.win] = true
      taken[pr.cell] = true
      placed[windows[pr.win].address] = pr.cell
    }
    var free = 0
    for (var n = 0; n < count; n++) {
      if (done[n]) continue
      while (taken[free]) free++
      taken[free] = true
      placed[windows[n].address] = free
    }
    slots = placed
  }

  function closeOverview(win) {
    if (!overviewOpen || busy()) return
    chosen = win
    destination = win && !win.shelved ? win.workspace : currentWorkspace()
    start("unoverview", false)
  }

  function overviewContent() {
    overviewShown++
    if (overviewPrimed || veiling.running || unveiled.running || overviewShown < windows.length) return
    veiling.restart()
  }

  Timer {
    id: veiling
    interval: 50
    onTriggered: {
      root.hypr("shelf_veil(true)")
      unveiled.restart()
    }
  }

  Timer {
    id: unveiled
    interval: 34
    onTriggered: {
      root.catchUp()
      root.overviewPrimed = true
      root.apply()
    }
  }

  function finishOverview() {
    veiling.stop()
    unveiled.stop()
    overviewPrimed = false
    if (chosen) hypr("shelf_bring('" + chosen.address + "'); shelf_veil(false)")
    else hypr("shelf_veil(false)")
    hide.restart()
  }

  Timer {
    id: hide
    interval: 80
    onTriggered: {
      root.overviewOpen = false
      root.chosen = null
      overview.t = 0
    }
  }

  PanelWindow {
    id: overview
    property real t: 0
    Behavior on t {
      enabled: root.catching
      NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
    }
    visible: root.overviewOpen && root.here !== null
    screen: root.here
    color: Qt.rgba(0, 0, 0, 0.35 * t)
    mask: Region { item: root.overviewPrimed ? overviewArea : null }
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
      id: overviewArea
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
          readonly property int slot: root.slots[win.address] !== undefined ? root.slots[win.address] : index
          readonly property var win: modelData
          readonly property int row: Math.floor(slot / overview.cols)
          readonly property int inRow: Math.min(overview.cols, overview.count - row * overview.cols)
          readonly property real cellX: overview.margin + (overview.areaWidth - inRow * overview.cellWidth) / 2 + (slot % overview.cols) * overview.cellWidth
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

          WindowView {
            id: frame
            x: card.homeX + (card.gridX - card.homeX) * card.t
            y: card.homeY + (card.gridY - card.homeY) * card.t
            width: card.homeW + (card.gridW - card.homeW) * card.t
            height: card.homeH + (card.gridH - card.homeH) * card.t
            opacity: card.home ? 1 : card.t
            toplevel: card.win.top
            onHasContentChanged: if (hasContent) root.overviewContent()

            MouseArea {
              id: cardArea
              anchors.fill: parent
              hoverEnabled: true
              onClicked: root.closeOverview(card.win)
            }
          }

          Caption {
            x: card.gridX + (card.gridW - width) / 2
            y: card.gridY + card.gridH + 6
            maxWidth: overview.cellWidth - 16
            text: card.win.title
            shown: cardArea.containsMouse && root.mode === ""
          }
        }
      }
    }
  }
}
