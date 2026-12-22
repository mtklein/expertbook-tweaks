import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

Scope {
  id: root
  property var windows: []
  property var showing: ({})
  property int front: -1
  readonly property string shelf: "special:shelf"

  property bool shelfOpen: false
  property real shelfT: 0
  property bool overviewOpen: false
  property bool desktopOpen: false
  property real desktopT: 0
  property var aside: ({})
  property var here: null
  readonly property var shelfItems: !shelfOpen ? [] : frozen ? frozen : shelved().filter(function(w) { return !incoming || w.address !== incoming.address }).concat(incoming ? [incoming] : [])
  readonly property var cards: windows.filter(function(w) { return !w.shelved })
  property bool shelfAlong: false
  readonly property real shelfReach: shelfWidth + shelfMargin + 12

  property var incoming: null
  property var frozen: null
  property string outgoing: ""
  property bool passing: false
  property bool pushing: false
  property bool joining: false
  property real pushRoom: 0
  property var before: []
  property var settled: null
  property string landed: ""
  property var order: []
  property string leaving: ""
  property bool parting: false
  readonly property real unpushed: pushing ? (1 - flight.t) * pushRoom : leaving !== "" ? flight.t * pushRoom : 0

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

  function hypr(code) { Hyprland.dispatch("function() " + code + " end") }

  property string after: ""

  function load(then) {
    after = then
    clients.running = true
  }

  Process {
    id: clients
    command: ["sh", "-c", "hyprctl -j clients; echo @@; hyprctl -j monitors"]
    stdout: StdioCollector {
      onStreamFinished: {
        var parts = String(text).split("\n@@\n")
        var data, screens
        try { data = JSON.parse(parts[0]) } catch (e) { data = [] }
        try { screens = JSON.parse(parts[1]) } catch (e) { screens = [] }
        var showing = {}, front = -1
        for (var m = 0; m < screens.length; m++) {
          showing[screens[m].id] = screens[m].activeWorkspace ? screens[m].activeWorkspace.id : 0
          if (screens[m].focused) front = screens[m].id
        }
        root.showing = showing
        root.front = front
        var list = []
        for (var j = 0; j < data.length; j++) {
          var c = data[j]
          var ws = c.workspace || {}
          var onShelf = ws.name === root.shelf
          if (!c.mapped || (!onShelf && !(ws.id > 0))) continue
          list.push({ address: c.address, title: String(c.title || c.class || ""), shelved: onShelf,
                      workspace: ws.id, w: Math.max(1, c.size[0]), h: Math.max(1, c.size[1]), seen: c.focusHistoryID,
                      x: c.at[0], y: c.at[1], monitor: c.monitor, full: c.fullscreen > 0, floating: c.floating === true })
        }
        list.sort(function(a, b) { return a.workspace - b.workspace || a.seen - b.seen })
        if (root.shelfOpen) root.order = root.shelfItems.map(function(w) { return w.address })
        root.windows = list
        var then = root.after
        root.after = ""
        if (then === "") root.settleLists()
        else root.prepare(then)
      }
    }
  }

  function shelved() {
    var list = windows.filter(function(w) { return w.shelved })
    if (order.length === 0) return list
    var kept = [], added = []
    for (var i = 0; i < list.length; i++) if (order.indexOf(list[i].address) < 0) added.push(list[i])
    for (var j = 0; j < order.length; j++)
      for (var k = 0; k < list.length; k++) if (list[k].address === order[j]) kept.push(list[k])
    return kept.concat(added)
  }

  function windowOf(address) {
    for (var i = 0; i < windows.length; i++) if (windows[i].address === address) return windows[i]
    return { address: address, title: "", shelved: false, workspace: 0, w: 1, h: 1, x: 0, y: 0, seen: 99, monitor: -1, full: false, floating: false }
  }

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

  function sits(win) {
    if (!win || win.shelved) return false
    if (win.monitor === front) return win.workspace === destination
    return showing[win.monitor] === win.workspace
  }

  function screenGlyph(monitorId) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) if (monitors[i].id === monitorId) return /^eDP/.test(String(monitors[i].name)) ? "󰌢" : "󰍹"
    return ""
  }

  function currentWorkspace() {
    return showing[front] || 0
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

  function recall() {
    if (mode === "") {
      if (desktopOpen) start("undesktop", false)
      return
    }
    if (mode !== "desktop" && mode !== "undesktop") return
    axis = ""
    if (!ready) {
      mode = ""
      fingers = false
      return
    }
    released = true
    settleTo(mode === "undesktop" ? 1 : 0)
  }

  function start(what, byHand, fast) {
    if (mode !== "" || (clients.running && what !== "undesktop")) return
    if (desktopOpen && what !== "undesktop") {
      if (!byHand) start("undesktop", false)
      return
    }
    quick = fast === true || (!byHand && (what === "minimize" || what === "restore"))
    ready = false
    mode = what
    p = 0
    fingers = byHand
    released = false
    total = 0
    samples = []
    if (what === "unshelf" || what === "unoverview" || what === "undesktop") {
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
        hypr("shelf_landed('" + outgoing + "')")
        mode = ""
        shelfOpen = false
        return
      }
      ready = true
      apply()
      if (!fingers) settleTo(1)
      else if (released) settle()
      return
    }
    if (what === "swap") {
      if (prepareSwap()) mode = "swap"
      else mode = "unoverview"
      ready = true
      apply()
      settleTo(1)
      return
    }
    if (what === "minimize") ok = prepareFlight()
    else if (what === "tuck") ok = prepareTuck()
    else if (what === "untuck") ok = prepareUntuck()
    else if (what === "restore") {
      ok = prepareRestore()
      if (ok && !passing) {
        complete(true)
        return
      }
    }
    else if (what === "shelf") ok = prepareShelf()
    else if (what === "overview") ok = prepareOverview()
    else if (what === "desktop") ok = prepareDesktop()
    if (!ok) {
      mode = ""
      return
    }
    ready = true
    if (fingers && (what === "minimize" || what === "tuck" || what === "untuck" || what === "overview" || what === "desktop")) catchUp()
    apply()
    if (!fingers || released) settle()
  }

  function apply() {
    if (!ready) return
    if (mode === "minimize") {
      flight.t = p * (1 - lag)
      if (passing) shelfT = flight.t
    } else if (mode === "tuck") {
      flight.t = p * (1 - lag)
      tuckT = flight.t
      if (joining) shelfT = flight.t
    } else if (mode === "untuck") {
      flight.t = p * (1 - lag)
      tuckT = flight.t
      if (parting) shelfT = 1 - flight.t
    } else if (mode === "restore") shelfT = p
    else if (mode === "swap") {
      flight.t = p
      overview.t = 1 - p
      if (joining) shelfT = p
    } else if (mode === "depart") {
      flight.t = p
      shelfT = settled ? 1 : 1 - p
      if (overviewOpen) overview.t = 1 - p
    } else if (mode === "shelf") shelfT = p
    else if (mode === "unshelf") shelfT = 1 - p
    else if (mode === "overview") {
      overview.t = p * (1 - lag)
      if (shelfAlong) shelfT = overview.t
    } else if (mode === "unoverview") {
      overview.t = 1 - p
      if (shelfAlong) shelfT = overview.t
    } else if (mode === "desktop") desktopT = p * (1 - lag)
    else if (mode === "undesktop") desktopT = 1 - p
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

  function settleTo(target) {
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
        hypr("shelf_send('" + flight.win.address + "')")
        flight.visible = false
        if (passing) linger.restart()
      } else {
        flight.visible = false
        incoming = null
        if (passing) shelfOpen = false
      }
      pushing = false
    } else if (was === "tuck") {
      if (done) hypr("shelf_send('" + flight.win.address + "')")
      flight.visible = false
      landing = true
      if (done) {
        cells = cellsNext
        groups = groupsNext
      } else incoming = null
      tuckT = 0
      cellsNext = ({})
      groupsNext = []
      landing = false
      pushing = false
      if (joining && !done) {
        shelfAlong = false
        shelfOpen = false
      }
      joining = false
    } else if (was === "untuck") {
      var out = flight.win.address
      landing = true
      if (done) {
        hypr("shelf_untuck('" + out + "')")
        cells = cellsNext
        groups = groupsNext
        windows = windows.map(function(w) { return w.address === out ? onDesk(w) : w })
      }
      leaving = ""
      tuckT = 0
      cellsNext = ({})
      groupsNext = []
      landing = false
      flight.visible = false
      if (parting && done) {
        shelfAlong = false
        shelfOpen = false
      }
      parting = false
    } else if (was === "restore") {
      if (done) {
        mode = "depart"
        ready = false
        if (covering(outgoing)) hypr("shelf_ask('" + outgoing + "')")
        else proceed()
        fingers = hand
        p = hand ? Math.max(0, Math.min(1, sign * total / reach)) : 0
      } else shelfOpen = false
    } else if (was === "swap") {
      shelfAlong = false
      finishOverview()
      swapDone()
    } else if (was === "depart" && settled) {
      if (done) {
        hypr("shelf_landed('" + outgoing + "')")
        shelfAlong = false
        if (overviewOpen) closed()
        landed = outgoing
        swapDone()
      } else {
        mode = "undo"
        glass = 0
        hypr("shelf_undo('" + outgoing + "', {" + lift.others.map(function(o) { return "'" + o.address + "'" }).join(",") + "})")
      }
    } else if (was === "depart") {
      flight.visible = false
      if (done) {
        hypr("shelf_landed('" + outgoing + "')")
        if (overviewOpen) closed()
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
    } else if (was === "desktop") {
      if (!done) desktopOpen = false
    } else if (was === "undesktop") {
      if (done) desktopOpen = false
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event) return
      var kind = String(event.name)
      if (root.closing && (kind === "workspacev2" || kind === "focusedmonv2")) root.closed()
      if (kind === "openwindow") root.recall()
      if (kind !== "custom") return
      var data = String(event.data)
      if (data.indexOf("shelf ") !== 0) return
      var words = data.slice(6).split(" ")
      var what = words[0]
      if (what === "begin") root.begin(words[1], Number(words[2]), Number(words[3]))
      else if (what === "at") root.pointer = Qt.point(Number(words[1]), Number(words[2]))
      else if (what === "move") root.track(Number(words[1]))
      else if (what === "end") root.release(words[2] === "cancelled")
      else if (what === "send") root.send(words[1])
      else if (what === "return") root.giveBack(words[1])
      else if (what === "brought" && root.mode === "depart" && !root.ready) root.load("depart")
      else if (what === "asked" && (root.mode === "swap" || root.mode === "depart") && !root.ready) root.raise(words[1] ? words[1].split(",") : [])
      else if (what === "picked" && root.mode === "swap" && !root.ready) root.load("swap")
      else if (what === "undone" && root.mode === "undo") root.undone()
      else if (what === "lost" && root.mode === "depart" && !root.ready) {
        lift.drop()
        root.mode = ""
        root.shelfOpen = false
      }
      else if (what === "changed" && (root.shelfOpen || root.overviewOpen || root.desktopOpen) && !root.busy()) refresh.restart()
    }
  }

  property string axis: ""
  property string hovered: ""
  property string returning: ""

  property point pointer: Qt.point(-1, -1)
  readonly property string selected: shelfOpen && mode === "" && !incoming && landed === "" ? hovered || nearest(pointer.x, pointer.y, overviewOpen) : ""

  function nearest(x, y, always) {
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
    if (always || least <= shelfWidth) return best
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
    if (horizontal && overviewOpen) {
      aim = direction === "right" ? cardAt(x, y) : shelfOpen && !incoming ? nearest(x, y, true) : ""
      if (aim === "") return
      what = direction === "right" ? "tuck" : "untuck"
    } else if (horizontal) {
      if (desktopOpen) return
      var grabbed = shelfOpen && direction === "left" && !incoming ? hovered || nearest(x, y) : ""
      if (grabbed !== "") {
        aim = grabbed
        what = "restore"
      } else if (shelfOpen) what = direction === "right" ? "unshelf" : ""
      else what = direction === "right" ? "minimize" : "shelf"
    } else {
      if (overviewOpen) what = direction === "down" ? "unoverview" : ""
      else if (desktopOpen) what = direction === "up" ? "undesktop" : ""
      else if (shelfOpen) return
      else what = direction === "up" ? "overview" : "desktop"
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

  function release(cancelled) {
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
    if (incoming && !busy() && shelved().some(function(w) { return w.address === incoming.address })) incoming = null
    if (returning !== "" && shelved().some(function(w) { return w.address === returning })) {
      returning = ""
      if (!busy()) {
        frozen = null
        outgoing = ""
      }
    }
    if (shelfOpen && !overviewOpen && !incoming && emptied && !busy()) start("unshelf", false)
    if (desktopOpen && cards.length === 0 && !busy()) desktopOpen = false
    if (overviewOpen && cards.length === 0 && count === 0 && !busy()) closeOverview(null)
    else if (overviewOpen && !busy()) placeOverview()
  }

  readonly property int shelfWidth: 216
  readonly property int shelfMargin: 22
  readonly property int shelfGap: 12

  function heightOf(list) {
    var sum = 0
    for (var i = 0; i < list.length; i++) sum += slotHeight(list[i]) + (i > 0 ? shelfGap : 0)
    return sum
  }

  function topOf(address) {
    var y = 0
    for (var i = 0; i < shelfItems.length; i++) {
      if (shelfItems[i].address === address) break
      y += slotHeight(shelfItems[i]) + shelfGap
      if (shelfItems[i].address === leaving) y -= unpushed
    }
    return y
  }

  readonly property real stackHeight: shelfItems.length === 0 ? 135 : heightOf(shelfItems)

  function slotHeight(w) { return Math.min(180, (shelfWidth - 24) * w.h / w.w + 24) }

  function grabbedWindow() {
    var w = null
    for (var i = 0; i < windows.length; i++) if (!windows[i].shelved && (aim ? windows[i].address === aim : windows[i].seen === 0)) w = windows[i]
    aim = ""
    return w
  }

  function prepareFlight() {
    var w = grabbedWindow()
    if (!w) return false
    var where = screenOf(w.monitor)
    if (!where) return false
    launch(w, where, Qt.rect(w.x - where.x, w.y - where.y, w.w, w.h))
    here = where
    passing = !shelfOpen
    pushing = shelfOpen && shelved().length > 0
    if (passing) shelfT = 0
    shelfOpen = true
    flight.visible = true
    return true
  }

  function prepareTuck() {
    var w = grabbedWindow()
    if (!w || !here || !cells[w.address]) return false
    var next = arrange(cards.filter(function(c) { return c.address !== w.address }), shelfReach)
    if (!next) return false
    launch(w, here, gridOf(cells[w.address], w))
    passing = false
    joining = !shelfAlong
    pushing = !joining && shelved().length > 0
    cellsNext = next.cells
    groupsNext = next.groups
    tuckT = 0
    if (joining) shelfT = 0
    shelfAlong = true
    shelfOpen = true
    flight.visible = true
    return true
  }

  function onDesk(w) {
    return Object.assign({}, w, { shelved: false, monitor: front, workspace: currentWorkspace() })
  }

  function prepareUntuck() {
    var list = shelved()
    var w = null
    for (var i = 0; i < list.length; i++) if (list[i].address === aim) w = list[i]
    aim = ""
    if (!w || !here) return false
    var last = list.length === 1
    var next = arrange(cards.concat([onDesk(w)]), last ? 0 : shelfReach)
    if (!next) return false
    linger.stop()
    passing = false
    pushing = false
    joining = false
    parting = last
    pushRoom = slotHeight(w) + shelfGap
    cellsNext = next.cells
    groupsNext = next.groups
    tuckT = 0
    flight.from = slotOf(list, w, here)
    flight.to = gridOf(next.cells[w.address], w)
    flight.t = 0
    flight.win = w
    flight.screen = here
    leaving = last ? "" : w.address
    flight.visible = true
    return true
  }

  function launch(w, where, from) {
    var stack = shelved().concat([w])
    var sum = shelfGap * (stack.length - 1)
    for (var k = 0; k < stack.length; k++) sum += slotHeight(stack[k])
    var box = slotHeight(w)
    var top = (where.height - sum) / 2 + sum - box
    var fit = Math.min((shelfWidth - 24) / w.w, (box - 24) / w.h)
    flight.from = from
    flight.to = Qt.rect(where.width - shelfMargin - shelfWidth + (shelfWidth - w.w * fit) / 2, top + (box - w.h * fit) / 2, w.w * fit, w.h * fit)
    flight.t = 0
    flight.win = w
    flight.screen = where
    pushRoom = box + shelfGap
    linger.stop()
    incoming = { address: w.address, title: w.title, shelved: true, w: w.w, h: w.h }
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
    before = windows
    outgoing = w.address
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
    flight.screen = here
    flight.win = w
    var list = arrivals()
    if (list.length > 0) {
      settled = frozen
      frozen = frozen.concat(list)
      pushing = true
      carry(list, frozen)
    }
    flight.visible = true
    return true
  }

  function arrivals() {
    return windows.filter(function(w) {
      return w.shelved && before.some(function(b) { return b.address === w.address && !b.shelved })
    })
  }

  function carry(list, stack) {
    pushRoom = 0
    var goals = {}
    for (var i = 0; i < list.length; i++) {
      pushRoom += slotHeight(list[i]) + shelfGap
      goals[list[i].address] = slotOf(stack, list[i], here)
    }
    lift.goals = goals
  }

  function covering(address) {
    var w = windowOf(address)
    var on = w.shelved ? currentWorkspace() : w.workspace
    return !w.full && windows.some(function(c) { return c.full && !c.shelved && c.workspace === on && c.address !== address })
  }

  function raise(list) {
    if (list.length === 0) return proceed()
    var others = []
    for (var i = 0; i < before.length; i++) {
      var w = before[i]
      if (list.indexOf(w.address) < 0) continue
      others.push({ address: w.address, from: overviewOpen && cells[w.address] ? gridOf(cells[w.address], w) : Qt.rect(w.x - here.x, w.y - here.y, w.w, w.h) })
    }
    held = others
    if (overviewOpen || !shelfOpen) hold()
    else shade(0)
  }

  property var held: []
  property real glass: 1

  function shade(to) {
    shading.stop()
    shading.from = glass
    shading.to = to
    shading.start()
  }

  NumberAnimation {
    id: shading
    target: root
    property: "glass"
    duration: 100
    onFinished: if (root.glass === 0) root.hold()
  }

  function hold() {
    flight.t = 0
    lift.goals = ({})
    lift.others = held
    lifted.restart()
  }

  Timer {
    id: lifted
    interval: 50
    onTriggered: {
      root.glass = 1
      root.proceed()
    }
  }

  function proceed() {
    if (ready) return
    if (mode === "swap") hypr("shelf_pick('" + chosen.address + "')")
    else if (mode === "depart") hypr("shelf_bring('" + outgoing + "', true)")
  }

  function prepareSwap() {
    var list = arrivals()
    if (list.length === 0) return false
    linger.stop()
    passing = false
    joining = !shelfAlong
    pushing = shelfAlong
    if (joining) shelfT = 0
    shelfOpen = true
    carry(list, shelfItems)
    return true
  }

  function swapDone() {
    flight.visible = false
    lift.drop()
    pushing = false
    joining = false
    settled = null
    passing = true
    linger.restart()
  }

  function undone() {
    flight.visible = false
    lift.drop()
    shade(1)
    pushing = false
    frozen = settled
    settled = null
    returning = outgoing
    mode = ""
    refresh.restart()
  }

  function prepareShelf() {
    here = screen()
    shelfT = 0
    shelfOpen = true
    return true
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
    order = []
    glass = 1
    pushing = false
    settled = null
    lift.drop()
    landed = ""
    pointer = Qt.point(-1, -1)
    passing = false
    incoming = null
    frozen = null
    outgoing = ""
    shelfT = 0
    hovered = ""
    returning = ""
  }

  function bring(w) {
    if (overviewOpen && !w.shelved) {
      closeOverview(w)
      return
    }
    giveBack(w.address)
  }

  PanelWindow {
    id: lift
    property var others: []
    property var goals: ({})
    visible: others.length > 0 && root.here !== null
    screen: root.here
    color: "transparent"
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "shell-lift"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    function drop() {
      others = []
      goals = ({})
    }

    Repeater {
      model: lift.others
      WindowView {
        required property var modelData
        readonly property rect from: modelData.from
        readonly property rect to: lift.goals[modelData.address] || from
        x: from.x + (to.x - from.x) * flight.t
        y: from.y + (to.y - from.y) * flight.t
        width: from.width + (to.width - from.width) * flight.t
        height: from.height + (to.height - from.height) * flight.t
        address: modelData.address
        level: 0.9
      }
    }
  }

  PanelWindow {
    id: flight
    property var win: null
    property rect from: Qt.rect(0, 0, 1, 1)
    property rect to: Qt.rect(0, 0, 1, 1)
    property real t: 0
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
      root.start("overview", false)
    }
    function minimize(): void { root.start("minimize", false) }
    function desktop(): void { root.start(root.desktopOpen ? "undesktop" : "desktop", false) }
  }

  component Title: Rectangle {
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
      address: root.landed === thumb.win.address || lift.others.some(function(o) { return o.address === thumb.win.address }) ? "" : thumb.win.address
      level: 1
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

    Title {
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
    readonly property real stackY: ((root.here ? root.here.height : 0) - root.stackHeight + root.unpushed) / 2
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
      opacity: Math.min(1, root.shelfT * 2)
      focus: true
      Keys.onEscapePressed: {
        if (root.overviewOpen) root.closeOverview(null)
        else if (!root.busy()) root.start("unshelf", false)
      }

      Rectangle {
        x: column.x - 12
        y: column.y - 12
        width: column.width + 24
        height: root.stackHeight - root.unpushed + 24
        radius: Theme.radius
        opacity: root.glass
        color: Qt.rgba(0, 0, 0, 0.55)
      }

      Item {
        id: column
        x: parent.width - root.shelfMargin - root.shelfWidth
        y: side.stackY
        width: root.shelfWidth
        height: root.stackHeight
        Repeater {
          model: ScriptModel {
            objectProp: "address"
            values: root.shelfItems
          }
          Thumb {
            required property var modelData
            y: root.topOf(modelData.address)
            win: modelData
            boxWidth: root.shelfWidth
            boxHeight: root.slotHeight(modelData)
          }
        }
      }
    }
  }

  property int destination: 0
  property var chosen: null

  function prepareOverview() {
    if (cards.length === 0 && shelved().length === 0) return false
    here = screen()
    destination = currentWorkspace()
    shelfAlong = shelved().length > 0
    if (shelfAlong) {
      linger.stop()
      passing = false
      shelfT = 0
      shelfOpen = true
    }
    placeOverview()
    overview.t = 0
    overviewOpen = true
    return true
  }

  property var cells: ({})
  property var groups: []
  property var cellsNext: ({})
  property var groupsNext: []
  property real tuckT: 0
  property bool landing: false

  function placeOverview() {
    var placed = arrange(cards, shelfAlong ? shelfReach : 0)
    if (!placed) return
    cells = placed.cells
    groups = placed.groups
  }

  function gridOf(cell, win) {
    var fit = Math.max(0.01, Math.min((cell.w - 32) / win.w, (cell.h - 48) / win.h, 1))
    var w = win.w * fit, h = win.h * fit
    return Qt.rect(cell.x + (cell.w - w) / 2, cell.y + (cell.h - 24 - h) / 2, w, h)
  }

  function groupOf(list, id) {
    for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i]
    return null
  }

  function cardAt(x, y) {
    if (!here) return ""
    for (var i = 0; i < cards.length; i++) {
      var cell = cells[cards[i].address]
      if (!cell) continue
      var box = gridOf(cell, cards[i])
      var dx = x - here.x - box.x, dy = y - here.y - box.y
      if (dx >= 0 && dx < box.width && dy >= 0 && dy < box.height) return cards[i].address
    }
    return ""
  }

  function arrange(cards, room) {
    if (cards.length === 0) return { cells: {}, groups: [] }
    var margin = overview.margin, pad = 14, top = 26, gap = 20, aspect = 1.6
    var areaWidth = here.width - 2 * margin - room
    var areaHeight = here.height - 2 * margin
    var byKey = {}, order = []
    for (var i = 0; i < cards.length; i++) {
      var w = cards[i]
      var key = String(w.monitor)
      if (!byKey[key]) {
        byKey[key] = { label: screenGlyph(w.monitor), members: [], id: w.monitor }
        order.push(byKey[key])
      }
      byKey[key].members.push(w)
    }
    order.sort(function(a, b) { return a.id - b.id })
    if (order.length === 1) return { cells: placeAlone(order[0].members, areaWidth, areaHeight, margin), groups: [] }

    function shape(n) {
      var cols = Math.ceil(Math.sqrt(n))
      return { cols: cols, rows: Math.ceil(n / cols) }
    }

    function layout(cw) {
      var ch = cw / aspect
      var lines = [], line = null
      for (var g = 0; g < order.length; g++) {
        var sh = shape(order[g].members.length)
        var bw = sh.cols * cw + 2 * pad
        var bh = sh.rows * ch + top + pad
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
    if (!fitted) return null

    var placed = {}, panels = []
    var y = margin + (areaHeight - fitted.total) / 2
    for (var li = 0; li < fitted.lines.length; li++) {
      var ln = fitted.lines[li]
      var x = margin + (areaWidth - ln.width) / 2
      for (var bi = 0; bi < ln.blocks.length; bi++) {
        var bl = ln.blocks[bi]
        var by = y + (ln.height - bl.h) / 2
        panels.push({ x: x, y: by, w: bl.w, h: bl.h, label: bl.group.label, id: bl.group.id })
        var ox = x + pad, oy = by + top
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
          if (!sits(win)) continue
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
    return { cells: placed, groups: panels }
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
    return placed
  }

  function prepareDesktop() {
    if (cards.length === 0) return false
    var screens = Quickshell.screens
    var out = 48, moves = {}
    for (var i = 0; i < cards.length; i++) {
      var w = cards[i], m = screenOf(w.monitor)
      if (!m) continue
      var beside = { left: false, right: false }
      for (var k = 0; k < screens.length; k++) {
        var o = screens[k]
        if (o === m || o.y >= m.y + m.height || o.y + o.height <= m.y) continue
        if (Math.abs(o.x + o.width - m.x) < 2) beside.left = true
        if (Math.abs(m.x + m.width - o.x) < 2) beside.right = true
      }
      var left = w.x + w.w / 2 < m.x + m.width / 2
      if (left && beside.left && !beside.right) left = false
      else if (!left && beside.right && !beside.left) left = true
      moves[w.address] = left ? m.x - out - w.w - w.x : m.x + m.width + out - w.x
    }
    aside = moves
    here = screen()
    desktopT = 0
    desktopOpen = true
    return true
  }

  onDesktopOpenChanged: if (!desktopOpen) desktopT = 0

  Connections {
    target: Quickshell
    function onScreensChanged() { root.desktopOpen = false }
  }

  Variants {
    model: Quickshell.screens
    PanelWindow {
      id: bare
      required property var modelData
      screen: modelData
      visible: root.desktopOpen
      color: "transparent"
      anchors {
        top: true
        bottom: true
        left: true
        right: true
      }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Top
      mask: Region {
        item: bareArea
        Region {
          item: barHole
          intersection: Intersection.Subtract
        }
      }

      Item {
        id: barHole
        anchors.right: parent.right
        width: String(bare.modelData.name) === Panels.mainScreen ? Panels.reach : 0
        height: Theme.barHeight
      }
      WlrLayershell.namespace: "shell-desktop"
      WlrLayershell.keyboardFocus: root.here === modelData ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

      MouseArea {
        id: bareArea
        anchors.fill: parent
        onClicked: root.recall()
      }

      FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.recall()

        Repeater {
          model: root.desktopOpen ? root.cards.filter(function(w) { return root.screenOf(w.monitor) === bare.modelData }) : []
          WindowView {
            required property var modelData
            x: modelData.x - bare.modelData.x + (root.aside[modelData.address] || 0) * root.desktopT
            y: modelData.y - bare.modelData.y
            width: modelData.w
            height: modelData.h
            address: modelData.address
            level: (modelData.full ? 2 : modelData.floating ? 1 : 0) + 1 / (2 + modelData.seen)
          }
        }
      }
    }
  }

  function closeOverview(win) {
    if (!overviewOpen || busy()) return
    chosen = win
    destination = win && !win.shelved ? win.workspace : currentWorkspace()
    if (win && covering(win.address)) {
      before = windows
      quick = false
      ready = false
      fingers = false
      released = false
      p = 0
      mode = "swap"
      hypr("shelf_ask('" + win.address + "')")
      return
    }
    start("unoverview", false)
  }

  readonly property int desk: currentWorkspace()
  property bool closing: false

  function finishOverview() {
    if (chosen) hypr("shelf_bring('" + chosen.address + "')")
    if (desk === destination) closed()
    else {
      closing = true
      unanswered.restart()
    }
  }

  Timer {
    id: unanswered
    interval: 500
    onTriggered: if (root.closing) root.closed()
  }

  function closed() {
    closing = false
    unanswered.stop()
    overviewOpen = false
    chosen = null
    overview.t = 0
    if (shelfAlong) {
      shelfAlong = false
      shelfOpen = false
    }
  }

  PanelWindow {
    id: overview
    property real t: 0
    visible: root.overviewOpen && root.here !== null
    screen: root.here
    color: Qt.rgba(0, 0, 0, 0.35 * t)
    mask: Region { item: overviewArea }
    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "shell-overview"
    WlrLayershell.keyboardFocus: root.chosen !== null || root.mode === "restore" || root.outgoing !== "" ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive

    readonly property real margin: 60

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
        model: ScriptModel {
          values: root.overviewOpen ? root.groups.concat(root.groupsNext.filter(function(g) { return !root.groupOf(root.groups, g.id) })).map(function(g) { return g.id }) : []
        }
        Rectangle {
          id: panel
          required property var modelData
          readonly property bool fresh: !root.groupOf(root.groups, modelData)
          readonly property var now: root.groupOf(fresh ? root.groupsNext : root.groups, modelData) || { x: 0, y: 0, w: 0, h: 0, label: "" }
          readonly property var next: root.tuckT > 0 ? root.groupOf(root.groupsNext, modelData) : null
          readonly property real mix: next ? root.tuckT : 0
          property rect base: Qt.rect(now.x, now.y, now.w, now.h)
          Behavior on base {
            enabled: !root.landing
            PropertyAnimation { duration: 200; easing.type: Easing.OutCubic }
          }
          x: base.x + ((next ? next.x : 0) - base.x) * mix
          y: base.y + ((next ? next.y : 0) - base.y) * mix
          width: base.width + ((next ? next.w : 0) - base.width) * mix
          height: base.height + ((next ? next.h : 0) - base.height) * mix
          radius: 14
          color: Qt.rgba(1, 1, 1, 0.07)
          opacity: overview.t * (fresh ? root.tuckT : next ? 1 : 1 - root.tuckT)

          BarText {
            x: 14
            y: 6
            text: panel.now.label
            color: Qt.rgba(1, 1, 1, 0.55)
            font.pixelSize: 13
          }
        }
      }

      Repeater {
        model: ScriptModel {
          values: root.overviewOpen ? root.cards.map(function(w) { return w.address }) : []
        }
        Item {
          id: card
          required property var modelData
          readonly property var win: root.windowOf(modelData)
          readonly property var cell: root.cells[modelData] || { x: 0, y: 0, w: 1, h: 1 }
          readonly property var next: root.tuckT > 0 && root.cellsNext[modelData] ? root.gridOf(root.cellsNext[modelData], win) : null
          readonly property real mix: next ? root.tuckT : 0
          property rect base: root.gridOf(cell, win)
          Behavior on base {
            enabled: !root.landing && overview.t === 1
            PropertyAnimation { duration: 200; easing.type: Easing.OutCubic }
          }
          readonly property real gridW: base.width + ((next ? next.width : 0) - base.width) * mix
          readonly property real gridH: base.height + ((next ? next.height : 0) - base.height) * mix
          readonly property real gridX: base.x + ((next ? next.x : 0) - base.x) * mix
          readonly property real gridY: base.y + ((next ? next.y : 0) - base.y) * mix
          readonly property bool home: root.here !== null && root.sits(win)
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

            MouseArea {
              id: cardArea
              anchors.fill: parent
              hoverEnabled: true
              onClicked: root.closeOverview(card.win)
            }
          }

          Title {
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
