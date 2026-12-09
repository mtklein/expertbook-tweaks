import QtQuick

Item {
  id: root
  visible: Launches.slow
  width: visible ? Theme.slot : 0
  height: Theme.barHeight

  Canvas {
    id: dial
    readonly property int size: 14
    width: size
    height: size
    anchors.centerIn: parent
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var c = width / 2
      ctx.lineCap = "round"
      ctx.lineWidth = Math.max(1.5, width * 0.11)
      ctx.strokeStyle = Theme.barText
      for (var i = 0; i < 12; i++) {
        var a = i * Math.PI / 6
        ctx.globalAlpha = 0.15 + 0.85 * (i / 11)
        ctx.beginPath()
        ctx.moveTo(c + Math.sin(a) * c * 0.45, c - Math.cos(a) * c * 0.45)
        ctx.lineTo(c + Math.sin(a) * c * 0.92, c - Math.cos(a) * c * 0.92)
        ctx.stroke()
      }
    }

    Timer {
      running: root.visible
      interval: 83
      repeat: true
      onTriggered: dial.rotation = (dial.rotation + 30) % 360
    }
  }
}
