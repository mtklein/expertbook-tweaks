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
  readonly property var shelfItems: !shelfOpen ? [] : frozen ? frozen : shelved().filter(function(w) { return !incoming || w.address !== incoming.address }).concat(incoming ? [incoming] : [])
  readonly property bool shelfPrimed: shelfCount === shelfItems.length && shelfShown >= shelfCount
  property int overviewShown: 0
  property bool overviewPrimed: false
  property bool desks: false
  property bool wantDesks: false
  readonly property var cards: windows.filter(function(w) { return !w.shelved })
  property bool shelfAlong: false
  readonly property real shelfRoom: shelfAlong ? shelfWidth + shelfMargin + 12 : 0

  property var incoming: null
  property var frozen: null
  property string outgoing: ""
  property bool outgoingGone: false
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
  property real lag: 0
  onLagChanged: apply()

  function catchUp() {
    lag = 1
    caught.restart()
  }

  NumberAnimation {
    id: caught
    target: root
    property: "lag"
    from: 1
    to: 0
    duration: 140
    easing.type: Easing.OutCubic
  }
  readonly property real reach: 280

  function address(t) {
    var a = String(t.address)
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }

  function hypr(code) { Quickshell.execDetached(["hyprctl", "eval", code]) }

  property int flights: 0

  function reveal(code) {
    revealer.number = flights
    revealer.exec(["hyprctl", "eval", code])
  }

  function stayUp() {
    flights++
    touchdown.stop()
    flight.visible = false
  }

  Process {
    id: revealer
    property int number: 0
    onExited: if (revealer.number === root.flights) touchdown.restart()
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

  property string aim: ""

  function giveBack(address) {
    if (busy()) return
    aim = address
    start("restore", false)
  }

  function send(address) {
    if (busy()) return
    aim = address
    start("minimize", false)
  }

  property bool quick: false

  function start(what, byHand, fast) {
    if (busy()) return
    held = -1
    quick = fast === true || (!byHand && (what === "minimize" || what === "restore"))
    ready = false
    mode = what
    p = 0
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
    if (what === "depart") {
      if (!prepareDepart()) {
        hypr("shelf_show('" + outgoing + "')")
        mode = ""
        shelfOpen = false
      }
      return
    }
    if (what === "minimize") ok = prepareFlight()
    else if (what === "restore") {
      ok = prepareRestore()
      if (ok && !passing) {
        complete(true)
        return
      }
    }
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
      flight.t = flight.hidden ? p * (1 - lag) : 0
      if (passing) shelfT = flight.t
    } else if (mode === "restore") shelfT = p
    else if (mode === "depart") {
      flight.t = p
      shelfT = 1 - p
    } else if (mode === "shelf") shelfT = p
    else if (mode === "unshelf") shelfT = 1 - p
    else if (mode === "overview") {
      overview.t = overviewPrimed ? p * (1 - lag) : 0
      if (shelfAlong) shelfT = overview.t
    } else if (mode === "unoverview") {
      overview.t = 1 - p
      if (shelfAlong) shelfT = overview.t
    }
  }

  onPChanged: apply()

  function settle() {
    if (!fingers) {
      settleTo(1)
      return
    }
    settleTo(p + (released ? flick : speed()) * 200 > 0.5 ? 1 : 0)
  }

  property real flick: 0

  function speed() {
    if (samples.length < 2) return 0
    var last = samples[samples.length - 1]
    if (Date.now() - last.at > 80) return 0
    for (var i = 0; i < samples.length - 1; i++) {
      var dt = last.at - samples[i].at
      if (dt <= 80 && dt > 0) return (last.p - samples[i].p) / dt
    }
    for (var j = samples.length - 2; j >= 0; j--)
      if (samples[j].at < last.at) return (last.p - samples[j].p) / (last.at - samples[j].at)
    return 0
  }

  property real held: -1

  function settleTo(target) {
    if ((mode === "overview" && !overviewPrimed) || (mode === "minimize" && !flight.hidden)) {
      held = target
      return
    }
    glide.stop()
    glide.from = p
    glide.to = target
    glide.duration = fingers ? Math.max(120, 320 * Math.abs(target - p)) : quick ? 160 : 320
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
    var hand = fingers
    mode = ""
    fingers = false
    if (was === "minimize") {
      if (done) {
        flight.gone = true
        hypr("shelf_send('" + flight.win.address + "')")
        if (incomingReady) land()
      } else {
        reveal("shelf_hide('" + flight.win.address + "', false)")
        incoming = null
        if (passing) shelfOpen = false
      }
    } else if (was === "restore") {
      if (done) {
        hypr("shelf_bring('" + outgoing + "', true)")
        mode = "depart"
        ready = false
        fingers = hand
        p = hand ? Math.max(0, Math.min(1, sign * total / reach)) : 0
        settling.restart()
      } else shelfOpen = false
    } else if (was === "depart") {
      if (done) {
        reveal("shelf_show('" + outgoing + "')")
        shelfOpen = false
      } else {
        returning = outgoing
        hypr("shelf_send('" + outgoing + "')")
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
      if (what === "begin") root.begin(words[1], Number(words[2]), Number(words[3]))
      else if (what === "at") root.pointer = Qt.point(Number(words[1]), Number(words[2]))
      else if (what === "move") root.track(Number(words[1]))
      else if (what === "end") root.release(Number(words[1]), words[2] === "cancelled")
      else if (what === "send") root.send(root.address({ address: words[1] }))
      else if (what === "return") root.giveBack(root.address({ address: words[1] }))
      else if (what === "changed" && (root.shelfOpen || root.overviewOpen) && !root.busy()) refresh.restart()
    }
  }

  property string axis: ""
  property string hovered: ""
  property string returning: ""

  property point pointer: Qt.point(-1, -1)
  readonly property string selected: shelfOpen && mode === "" && !incoming ? hovered || nearest(pointer.x, pointer.y) : ""

  function nearest(x, y) {
    if (!here || !(x >= 0)) return ""
    var list = shelfItems
    var best = "", least = Infinity
    for (var i = 0; i < list.length; i++) {
      var slot = slotOf(list, list[i], here)
      var dx = Math.max(here.x + slot.x - x, 0, x - here.x - slot.x - slot.width)
      var dy = Math.max(here.y + slot.y - y, 0, y - here.y - slot.y - slot.height)
      var d = Math.sqrt(dx * dx + dy * dy)
      if (d < least) {
        least = d
        best = list[i].address
      }
    }
    if (least <= shelfWidth) return best
    var desk = currentWorkspace()
    var covered = windows.some(function(w) {
      return !w.shelved && w.workspace === desk && x >= w.x && x < w.x + w.w && y >= w.y && y < w.y + w.h
    })
    return covered ? "" : best
  }

  function begin(direction, x, y) {
    axis = ""
    if (busy()) return
    var horizontal = direction === "left" || direction === "right"
    var what = ""
    if (horizontal) {
      if (overviewOpen) return
      var grabbed = shelfOpen && direction === "left" && !incoming ? hovered || nearest(x, y) : ""
      if (grabbed !== "") {
        aim = grabbed
        what = "restore"
      } else if (shelfOpen) what = direction === "right" ? "unshelf" : ""
      else what = direction === "right" ? "minimize" : "shelf"
    } else {
      if (overviewOpen) what = direction === (desks ? "up" : "down") ? "unoverview" : ""
      else if (shelfOpen) return
      else {
        what = "overview"
        wantDesks = direction === "down"
      }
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
    flick = speed()
    if (ready) settle()
  }

  Timer {
    id: refresh
    interval: 100
    onTriggered: root.load("")
  }

  property int shelvedBefore: 0

  function settleLists() {
    var count = shelved().length
    var emptied = count === 0 && shelvedBefore > 0
    shelvedBefore = count
    if (returning !== "" && shelved().some(function(w) { return w.address === returning })) {
      returning = ""
      if (!busy()) {
        frozen = null
        outgoing = ""
        outgoingGone = false
        flight.visible = false
      }
    }
    if (shelfOpen && !overviewOpen && !incoming && emptied && !busy()) start("unshelf", false)
    if (overviewOpen && cards.length === 0 && !busy()) closeOverview(null)
    else if (overviewOpen && !busy()) desks ? placeDesks() : placeOverview()
  }

  readonly property int shelfWidth: 216
  readonly property int shelfMargin: 22
  readonly property int shelfGap: 12

  function slotHeight(w) { return Math.min(180, (shelfWidth - 24) * w.h / w.w + 24) }

  function prepareFlight() {
    var w = null
    for (var i = 0; i < windows.length; i++) if (!windows[i].shelved && (aim ? windows[i].address === aim : windows[i].seen === 0)) w = windows[i]
    aim = ""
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
    stayUp()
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

  Timer {
    id: settling
    interval: 80
    onTriggered: if (root.mode === "depart") root.load("depart")
  }

  function slotOf(list, w, where) {
    var sum = shelfGap * (list.length - 1)
    for (var k = 0; k < list.length; k++) sum += slotHeight(list[k])
    var y = (where.height - sum) / 2
    for (var j = 0; j < list.length; j++) {
      if (list[j].address === w.address) break
      y += slotHeight(list[j]) + shelfGap
    }
    var box = slotHeight(w)
    var fit = Math.min((shelfWidth - 24) / w.w, (box - 24) / w.h)
    return Qt.rect(where.width - shelfMargin - shelfWidth + (shelfWidth - w.w * fit) / 2, y + (box - w.h * fit) / 2, w.w * fit, w.h * fit)
  }

  function prepareRestore() {
    var list = shelved()
    var w = null
    for (var i = 0; i < list.length; i++) if (list[i].address === aim) w = list[i]
    aim = ""
    if (!w) return false
    linger.stop()
    here = screen()
    if (!here) return false
    frozen = list
    outgoing = w.address
    outgoingGone = false
    passing = !shelfOpen
    if (passing) shelfT = 0
    shelfOpen = true
    return true
  }

  function prepareDepart() {
    var old = null
    for (var i = 0; i < frozen.length; i++) if (frozen[i].address === outgoing) old = frozen[i]
    var w = null
    for (var j = 0; j < windows.length; j++) if (windows[j].address === outgoing && !windows[j].shelved) w = windows[j]
    if (!old || !w || !here) return false
    var where = screenOf(w.monitor) || here
    flight.from = slotOf(frozen, old, here)
    flight.to = Qt.rect(w.x - where.x, w.y - where.y, w.w, w.h)
    flight.t = 0
    flight.gone = true
    flight.hidden = true
    stayUp()
    flight.screen = here
    flight.win = w
    flight.visible = true
    return true
  }

  function departShown() {
    if (mode !== "depart" || ready) return
    outgoingGone = true
    ready = true
    apply()
    if (fingers && !released) return
    if (fingers) settle()
    else settleTo(1)
  }

  function prepareShelf() {
    here = screen()
    shelfT = 0
    shelfOpen = true
    return true
  }

  function land() {
    arrived = true
    touchdown.restart()
    if (passing) {
      linger.restart()
    }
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
    interval: 250
    onTriggered: {
      if (root.passing && root.shelfOpen && !root.busy()) root.start("unshelf", false, true)
      root.passing = false
    }
  }

  onShelfOpenChanged: {
    hypr("shelf_watch(" + shelfOpen + ")")
    if (shelfOpen) return
    pointer = Qt.point(-1, -1)
    passing = false
    incoming = null
    frozen = null
    outgoing = ""
    outgoingGone = false
    arrived = false
    incomingReady = false
    shelfT = 0
    hovered = ""
    returning = ""
  }

  function bring(w) {
    if (overviewOpen) {
      closeOverview(w)
      return
    }
    if (!busy()) {
      giveBack(w.address)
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
      address: flight.win ? flight.win.address : ""
      level: 2
      onHasContentChanged: if (hasContent && root.mode === "depart") root.departShown()
      else if (hasContent && flight.win && !flight.hidden) cover.restart()
    }
  }

  Timer {
    id: cover
    interval: 34
    onTriggered: if (flight.win && root.mode === "minimize") coverer.exec(["hyprctl", "eval", "shelf_hide('" + flight.win.address + "', true)"])
  }

  Process {
    id: coverer
    onExited: covered.restart()
  }

  Timer {
    id: covered
    interval: 17
    onTriggered: root.takeOff()
  }

  Timer {
    interval: 500
    running: root.mode === "minimize" && !flight.hidden
    onTriggered: root.takeOff()
  }

  function takeOff() {
    if (mode !== "minimize" || flight.hidden) return
    catchUp()
    flight.hidden = true
    apply()
    if (held >= 0) {
      var target = held
      held = -1
      settleTo(target)
    }
  }

  GlobalShortcut {
    appid: "shell"
    name: "minimize"
    description: "Minimize window"
    onPressed: root.start("minimize", false)
  }

  IpcHandler {
    target: "shelf"
    function shelf(): void { root.start(root.shelfOpen ? "unshelf" : "shelf", false) }
    function overview(): void {
      if (root.overviewOpen) return root.closeOverview(null)
      root.wantDesks = false
      root.start("overview", false)
    }
    function desks(): void {
      if (root.overviewOpen) return root.closeOverview(null)
      root.wantDesks = true
      root.start("overview", false)
    }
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
      address: thumb.win.address
      level: 1
      opacity: (!thumb.win.incoming || root.arrived) && !(root.outgoingGone && thumb.win.address === root.outgoing) ? 1 : 0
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
      onContainsMouseChanged: if (containsMouse) root.hovered = thumb.win.address
      else if (root.hovered === thumb.win.address) root.hovered = ""
      Component.onDestruction: if (root.hovered === thumb.win.address) root.hovered = ""
    }

    Caption {
      anchors.horizontalCenter: frame.horizontalCenter
      anchors.top: frame.bottom
      anchors.topMargin: 2
      maxWidth: thumb.boxWidth
      text: thumb.win.title
      shown: thumbArea.containsMouse || root.selected === thumb.win.address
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
            values: root.shelfItems
          }
          Thumb {
            required property var modelData
            win: modelData
            boxWidth: 216
            boxHeight: root.slotHeight(modelData)
          }
        }
        Item {
          visible: root.shelfCount === 0
          width: 216
          height: 135
        }
      }
    }
  }

  property int destination: 0
  property var chosen: null

  function prepareOverview() {
    desks = wantDesks
    if (cards.length === 0) return false
    here = screen()
    destination = currentWorkspace()
    shelfAlong = shelved().length > 0
    if (shelfAlong) {
      linger.stop()
      passing = false
      shelfT = 0
      shelfOpen = true
    }
    if (desks) placeDesks()
    else placeOverview()
    overview.t = 0
    overviewShown = 0
    overviewPrimed = false
    overviewOpen = true
    return true
  }

  property var cells: ({})
  property var groups: []

  function placeOverview() {
    var margin = overview.margin, pad = 14, top = 26, gap = 20, aspect = 1.6
    var areaWidth = here.width - 2 * margin - shelfRoom
    var areaHeight = here.height - 2 * margin
    var byKey = {}, order = []
    for (var i = 0; i < cards.length; i++) {
      var w = cards[i]
      var key = w.shelved ? "shelf" : String(w.workspace)
      if (!byKey[key]) {
        byKey[key] = { key: key, label: w.shelved ? "" : String(w.workspace), members: [], shelf: w.shelved, id: w.shelved ? 1e9 : w.workspace }
        order.push(byKey[key])
      }
      byKey[key].members.push(w)
    }
    order.sort(function(a, b) { return a.id - b.id })
    var single = order.length === 1
    if (single) {
      placeAlone(order[0].members, areaWidth, areaHeight, margin)
      return
    }

    function shape(n) {
      if (!single) {
        var c = Math.ceil(Math.sqrt(n))
        return { cols: c, rows: Math.ceil(n / c) }
      }
      var best = 1, bestSize = 0
      for (var c2 = 1; c2 <= Math.max(1, n); c2++) {
        var size = Math.min(areaWidth / c2, areaHeight / Math.ceil(n / c2) * aspect)
        if (size > bestSize) { bestSize = size; best = c2 }
      }
      return { cols: best, rows: Math.ceil(n / best) }
    }

    function layout(cw) {
      var ch = cw / aspect
      var lines = [], line = null
      for (var g = 0; g < order.length; g++) {
        var sh = shape(order[g].members.length)
        var bw = sh.cols * cw + (single ? 0 : 2 * pad)
        var bh = sh.rows * ch + (single ? 0 : top + pad)
        if (bw > areaWidth) return null
        if (!line || line.width + gap + bw > areaWidth) {
          line = { width: bw, height: bh, blocks: [] }
          lines.push(line)
        } else {
          line.width += gap + bw
          line.height = Math.max(line.height, bh)
        }
        line.blocks.push({ group: order[g], shape: sh, w: bw, h: bh })
      }
      var total = gap * (lines.length - 1)
      for (var l = 0; l < lines.length; l++) total += lines[l].height
      if (total > areaHeight) return null
      return { lines: lines, total: total, cw: cw, ch: ch }
    }

    var lo = 20, hi = areaWidth, fitted = null
    for (var step = 0; step < 30; step++) {
      var mid = (lo + hi) / 2
      var tried = layout(mid)
      if (tried) { fitted = tried; lo = mid } else hi = mid
    }
    if (!fitted) fitted = layout(lo)
    if (!fitted) return

    var monitor = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.id : -1
    var placed = {}, panels = []
    var y = margin + (areaHeight - fitted.total) / 2
    for (var li = 0; li < fitted.lines.length; li++) {
      var ln = fitted.lines[li]
      var x = margin + (areaWidth - ln.width) / 2
      for (var bi = 0; bi < ln.blocks.length; bi++) {
        var bl = ln.blocks[bi]
        var by = y + (ln.height - bl.h) / 2
        if (!single) panels.push({ x: x, y: by, w: bl.w, h: bl.h, label: bl.group.label })
        var ox = x + (single ? 0 : pad), oy = by + (single ? 0 : top)
        var n = bl.group.members.length, cols = bl.shape.cols
        var slotsHere = []
        for (var k = 0; k < n; k++) {
          var row = Math.floor(k / cols)
          var inRow = Math.min(cols, n - row * cols)
          slotsHere.push({ x: ox + (cols - inRow) * fitted.cw / 2 + (k % cols) * fitted.cw, y: oy + row * fitted.ch, w: fitted.cw, h: fitted.ch })
        }
        var pairs = [], done = {}, taken = {}
        for (var m = 0; m < n; m++) {
          var win = bl.group.members[m]
          if (win.shelved || win.workspace !== destination || win.monitor !== monitor) continue
          var hx = win.x - here.x + win.w / 2, hy = win.y - here.y + win.h / 2
          for (var j = 0; j < n; j++)
            pairs.push({ win: m, cell: j, d: Math.pow(slotsHere[j].x + fitted.cw / 2 - hx, 2) + Math.pow(slotsHere[j].y + fitted.ch / 2 - hy, 2) })
        }
        pairs.sort(function(a, b) { return a.d - b.d })
        for (var q = 0; q < pairs.length; q++) {
          var pr = pairs[q]
          if (done[pr.win] || taken[pr.cell]) continue
          done[pr.win] = true
          taken[pr.cell] = true
          placed[bl.group.members[pr.win].address] = slotsHere[pr.cell]
        }
        var free = 0
        for (var r = 0; r < n; r++) {
          if (done[r]) continue
          while (taken[free]) free++
          taken[free] = true
          placed[bl.group.members[r].address] = slotsHere[free]
        }
        x += bl.w + gap
      }
      y += ln.height + gap
    }
    cells = placed
    groups = panels
  }

  function placeAlone(members, areaWidth, areaHeight, margin) {
    var padX = 32, padY = 48, most = 1
    var list = members.slice().sort(function(a, b) { return (a.y + a.h / 2) - (b.y + b.h / 2) })
    var n = list.length, best = 0, bestRows = null
    for (var cols = 1; cols <= n; cols++) {
      var rows = []
      for (var i = 0; i < n; i += cols)
        rows.push(list.slice(i, i + cols).sort(function(a, b) { return (a.x + a.w / 2) - (b.x + b.w / 2) }))
      var sc = most, tall = 0
      for (var r = 0; r < rows.length; r++) {
        var wide = 0, high = 0
        for (var k = 0; k < rows[r].length; k++) {
          wide += rows[r][k].w
          high = Math.max(high, rows[r][k].h)
        }
        sc = Math.min(sc, (areaWidth - rows[r].length * padX) / wide)
        tall += high
      }
      sc = Math.min(sc, (areaHeight - rows.length * padY) / tall)
      if (sc > best) { best = sc; bestRows = rows }
    }
    var placed = {}
    var total = 0
    var heights = []
    for (var a = 0; a < bestRows.length; a++) {
      var h = 0
      for (var b = 0; b < bestRows[a].length; b++) h = Math.max(h, bestRows[a][b].h * best + padY)
      heights.push(h)
      total += h
    }
    var y = margin + (areaHeight - total) / 2
    for (var c = 0; c < bestRows.length; c++) {
      var row = bestRows[c], width = 0
      for (var d = 0; d < row.length; d++) width += row[d].w * best + padX
      var x = margin + (areaWidth - width) / 2
      for (var e = 0; e < row.length; e++) {
        var cw = row[e].w * best + padX
        placed[row[e].address] = { x: x, y: y, w: cw, h: heights[c] }
        x += cw
      }
      y += heights[c]
    }
    cells = placed
    groups = []
  }

  function placeDesks() {
    var W = here.width, H = here.height, margin = overview.margin, gap = 36, label = 22, room = W - shelfRoom
    var ids = [destination]
    for (var i = 0; i < cards.length; i++) if (ids.indexOf(cards[i].workspace) < 0) ids.push(cards[i].workspace)
    ids.sort(function(a, b) { return a - b })
    var n = ids.length, best = 0, bestCols = 1
    for (var cols = 1; cols <= n; cols++) {
      var rows = Math.ceil(n / cols)
      var sc = Math.min((room - 2 * margin - gap * (cols - 1)) / cols / W, (H - 2 * margin - (gap + label) * (rows - 1) - label) / rows / H, 1)
      if (sc > best) { best = sc; bestCols = cols }
    }
    var dw = W * best, dh = H * best
    var rowCount = Math.ceil(n / bestCols)
    var total = rowCount * (dh + label) + (rowCount - 1) * gap
    var at = {}
    var panels = []
    for (var k = 0; k < n; k++) {
      var r = Math.floor(k / bestCols), c = k % bestCols
      var inRow = Math.min(bestCols, n - r * bestCols)
      var x = (room - inRow * dw - (inRow - 1) * gap) / 2 + c * (dw + gap)
      var y = (H - total) / 2 + label + r * (dh + label + gap)
      at[ids[k]] = { x: x, y: y }
      panels.push({ x: x, y: y, w: dw, h: dh, label: String(ids[k]), id: ids[k] })
    }
    var placed = {}
    for (var j = 0; j < cards.length; j++) {
      var w = cards[j], d = at[w.workspace]
      placed[w.address] = { x: d.x + (w.x - here.x) * best, y: d.y + (w.y - here.y) * best, w: w.w * best, h: w.h * best }
    }
    cells = placed
    groups = panels
  }

  function closeDesk(id) {
    if (!overviewOpen || busy()) return
    chosen = null
    destination = id
    start("unoverview", false)
  }

  function closeOverview(win) {
    if (!overviewOpen || busy()) return
    chosen = win
    destination = win && !win.shelved ? win.workspace : currentWorkspace()
    start("unoverview", false)
  }

  function overviewContent() {
    overviewShown++
    primeOverview()
  }

  onShelfPrimedChanged: if (shelfPrimed && overviewOpen) primeOverview()

  function primeOverview() {
    if (!overviewOpen || overviewPrimed || veiling.running || unveiled.running || overviewShown < cards.length) return
    if (shelfAlong && !shelfPrimed) return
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
      if (root.held >= 0) {
        var target = root.held
        root.held = -1
        root.settleTo(target)
      }
    }
  }

  function finishOverview() {
    veiling.stop()
    unveiled.stop()
    overviewPrimed = false
    if (chosen) hypr("shelf_bring('" + chosen.address + "'); shelf_veil(false)")
    else if (desks && destination !== currentWorkspace()) hypr("hl.dispatch(hl.dsp.focus({ workspace = '" + destination + "', on_current_monitor = true })); shelf_veil(false)")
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
      if (root.shelfAlong) {
        root.shelfAlong = false
        root.shelfOpen = false
      }
    }
  }

  PanelWindow {
    id: overview
    property real t: 0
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
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "shell-overview"
    WlrLayershell.keyboardFocus: root.overviewPrimed ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property real margin: 60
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
        model: root.overviewOpen ? root.groups : []
        Rectangle {
          id: panel
          required property var modelData
          readonly property bool home: root.desks && modelData.id === root.destination && root.here !== null
          readonly property real t: overview.t
          x: home ? modelData.x * t : modelData.x
          y: home ? modelData.y * t : modelData.y
          width: home ? root.here.width + (modelData.w - root.here.width) * t : modelData.w
          height: home ? root.here.height + (modelData.h - root.here.height) * t : modelData.h
          radius: root.desks ? 10 : 14
          color: Qt.rgba(1, 1, 1, root.desks ? 0.1 * t : 0.07)
          border.width: root.desks ? 1 : 0
          border.color: Qt.rgba(1, 1, 1, (home ? 0.45 : 0.22) * t)
          opacity: root.desks ? 1 : t

          BarText {
            x: root.desks ? 2 : 14
            y: root.desks ? -20 : 6
            text: panel.modelData.label
            color: Qt.rgba(1, 1, 1, 0.55)
            font.pixelSize: 11
            opacity: root.desks ? panel.t : 1
          }

          MouseArea {
            anchors.fill: parent
            enabled: root.desks
            onClicked: root.closeDesk(panel.modelData.id)
          }
        }
      }

      Repeater {
        model: root.overviewOpen ? root.cards : []
        Item {
          id: card
          required property var modelData
          readonly property var win: modelData
          readonly property var cell: root.cells[win.address] || { x: 0, y: 0, w: 1, h: 1 }
          readonly property real fit: Math.max(0.01, Math.min((cell.w - 32) / win.w, (cell.h - 48) / win.h, 1))
          readonly property real gridW: root.desks ? cell.w : win.w * fit
          readonly property real gridH: root.desks ? cell.h : win.h * fit
          readonly property real gridX: root.desks ? cell.x : cell.x + (cell.w - gridW) / 2
          readonly property real gridY: root.desks ? cell.y : cell.y + (cell.h - 24 - gridH) / 2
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
            address: card.win.address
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
            maxWidth: card.cell.w - 16
            text: card.win.title
            shown: cardArea.containsMouse && root.mode === ""
          }
        }
      }
    }
  }
}
