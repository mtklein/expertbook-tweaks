pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

Singleton {
  id: root
  property var views: []
  property string sent: "{}"

  function add(view) {
    views = views.concat([view])
  }

  function remove(view) {
    views = views.filter(function(v) { return v !== view })
    flush()
  }

  function entries() {
    var best = {}
    for (var i = 0; i < views.length; i++) {
      var box = views[i].box()
      if (!box) continue
      var old = best[box.address]
      if (!old || box.level > old.level) best[box.address] = box
    }
    var list = Object.keys(best).map(function(k) { return best[k] })
    list.sort(function(a, b) { return a.level - b.level })
    return list
  }

  function flush() {
    var list = entries()
    var text = "{" + list.map(function(b) {
      return "{window='address:" + b.address + "',x=" + b.x.toFixed(2) + ",y=" + b.y.toFixed(2) + ",w=" + b.w.toFixed(2) + ",h=" + b.h.toFixed(2) + ",a=" + b.a.toFixed(3) + "}"
    }).join(",") + "}"
    if (text !== sent) send(text)
    for (var i = 0; i < views.length; i++) if (views[i].address !== "" && !views[i].shown) views[i].shown = true
  }

  function send(text) {
    sent = text
    Hyprland.dispatch("function() hl.plugin.flight.show(" + text + ") end")
  }

  FrameAnimation {
    running: root.views.length > 0
    onTriggered: root.flush()
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.sent !== "{}"
    onTriggered: root.send(root.sent)
  }

  Component.onCompleted: send("{}")
}
