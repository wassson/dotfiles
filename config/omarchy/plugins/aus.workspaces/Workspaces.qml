import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "aus.workspaces"

  // Every monitor has workspaces 1-10 of its own, which Hyprland numbers in a
  // block of ten per monitor: 1-10, 11-20, and so on (see
  // default/hypr/monitor-workspaces.lua). Each bar shows only the active
  // workspace of its own monitor, numbered 1-10.
  readonly property int slots: 10
  property int previewWorkspace: 0

  readonly property var monitor: {
    var window = root.QsWindow.window
    var screen = window ? window.screen : null
    return screen ? Hyprland.monitorFor(screen) : Hyprland.focusedMonitor
  }
  readonly property string monitorName: root.monitor ? root.monitor.name : ""

  // Connector -> block, from the file Hyprland keeps them in.
  property var blocks: ({})

  function readBlocks(text) {
    var next = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    }
    root.blocks = next
  }

  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitors/workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readBlocks(text())
    onLoadFailed: root.readBlocks("")
  }

  function blockOf(id) {
    return Math.floor((id - 1) / root.slots)
  }

  function slotOf(id) {
    return (id - 1) % root.slots + 1
  }

  readonly property int activeId: root.previewWorkspace > 0
    ? root.previewWorkspace
    : (root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : -1)
  readonly property int activeSlot: root.activeId > 0 ? root.slotOf(root.activeId) : -1

  function activeWorkspaceId() {
    return root.activeId
  }

  // Until Hyprland has written the file, the workspace a monitor shows is in
  // its own block.
  readonly property int block: {
    var block = root.blocks[root.monitorName]
    if (block !== undefined) return block
    var active = root.activeWorkspaceId()
    return active > 0 ? root.blockOf(active) : 0
  }

  // The first five of the monitor's own, and any of the rest that exist. Used
  // for wheel scrolling through workspaces on this monitor.
  function workspaceIds() {
    var base = root.block * root.slots
    var ids = [base + 1, base + 2, base + 3, base + 4, base + 5]
    var guests = []
    var values = Hyprland.workspaces.values

    for (var i = 0; i < values.length; i++) {
      var id = values[i].id
      if (id <= 0) continue
      if (root.blockOf(id) === root.block) {
        if (ids.indexOf(id) === -1) ids.push(id)
      } else if (values[i].monitor && values[i].monitor.name === root.monitorName) {
        guests.push(id)
      }
    }

    ids.sort(function(left, right) { return left - right })
    guests.sort(function(left, right) { return left - right })
    return ids.concat(guests)
  }

  function dispatch(expression) {
    Hyprland.dispatch(expression)
  }

  function focusWorkspace(id) {
    if (root.blockOf(id) === root.block) {
      root.dispatch("o.workspaces.focus(" + root.slotOf(id) + ", \"" + root.monitorName + "\")")
    } else {
      root.dispatch("hl.dsp.focus({ workspace = \"" + id + "\" })")
    }
  }

  // A wheel notch moves one entry along the row, and a touchpad adds up its
  // smaller deltas until they make a notch's worth.
  property real wheelAccumulator: 0

  function scrollWorkspaces(delta) {
    var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
    root.wheelAccumulator = wheel.remainder
    if (wheel.steps === 0) return

    // Holds at either end rather than wrapping, so a touchpad swipe that runs
    // long stops on the last workspace.
    var ids = root.workspaceIds()
    var index = ids.indexOf(root.activeWorkspaceId())
    if (index === -1) return
    var target = ids[Util.clamp(index - wheel.steps, 0, ids.length - 1)]
    if (target !== ids[index]) root.focusWorkspace(target)
  }

  // The layout commands act on the focused workspace, so a click on another
  // monitor's bar focuses that monitor first.
  function cycleLayout() {
    if (!root.bar) return
    var command = "omarchy-hyprland-workspace-layout-toggle"
    if (root.monitor && !root.monitor.focused) {
      command = "hyprctl dispatch " + Util.shellQuote("hl.dsp.focus({ monitor = \"" + root.monitorName + "\" })") + " >/dev/null && " + command
    }
    root.bar.run(command)
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      // Quickshell credits every workspace switch to the focused monitor, as
      // the event doesn't say which one switched, and misses the workspace a
      // monitor falls back to when its own is moved away. Moving workspaces
      // between monitors switches the others, so ask Hyprland for the truth.
      // A workspace that changes number is only learned by asking too. Every
      // bar shares what Hyprland answers, so one asks after a plain switch.
      var switched = name === "workspacev2" && root.monitor !== null && root.monitor.focused
      if (switched || name === "moveworkspacev2" || name === "changeworkspaceid") {
        Hyprland.refreshMonitors()
        Hyprland.refreshWorkspaces()
      }
    }
  }

  readonly property real trailingGap: root.vertical ? 0 : Style.spaceReal(1.5)

  function pipPathForSlot(slot) {
    var layouts = {
      1: [[1, 1]],
      2: [[2, 0], [0, 2]],
      3: [[2, 0], [1, 1], [0, 2]],
      4: [[0, 0], [2, 0], [0, 2], [2, 2]],
      5: [[0, 0], [2, 0], [1, 1], [0, 2], [2, 2]],
      6: [[0, 0], [0, 1], [0, 2], [2, 0], [2, 1], [2, 2]],
      7: [[0, 0], [0, 1], [0, 2], [1, 1], [2, 0], [2, 1], [2, 2]],
      8: [[0, 0], [1, 0], [2, 0], [0, 1], [2, 1], [0, 2], [1, 2], [2, 2]],
      9: [[0, 0], [1, 0], [2, 0], [0, 1], [1, 1], [2, 1], [0, 2], [1, 2], [2, 2]]
    }
    var coords = layouts[slot]
    if (!coords) return ""
    var grid = [6.6, 12.0, 17.4]
    var r = slot === 1 ? 1.85 : 1.48
    var rs = r.toFixed(2)
    var parts = []
    for (var i = 0; i < coords.length; i++) {
      var cx = grid[coords[i][0]]
      var cy = grid[coords[i][1]]
      parts.push("M " + (cx - r).toFixed(2) + " " + cy.toFixed(2)
        + " A " + rs + " " + rs + " 0 1 0 " + (cx + r).toFixed(2) + " " + cy.toFixed(2)
        + " A " + rs + " " + rs + " 0 1 0 " + (cx - r).toFixed(2) + " " + cy.toFixed(2) + " Z")
    }
    return parts.join(" ")
  }

  implicitWidth: button.implicitWidth + trailingGap
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    anchors.rightMargin: root.trailingGap
    bar: root.bar
    labelVisible: false
    hasVisualContent: root.activeSlot > 0
    fixedWidth: vertical ? -1 : Style.bar.iconSlot
    fixedHeight: vertical ? Style.bar.iconSlot : -1
    onPressed: function() { root.cycleLayout() }
    onWheelMoved: function(delta) { root.scrollWorkspaces(delta) }

    Item {
      id: die
      anchors.centerIn: parent
      readonly property real iconExtent: Math.round(Style.bar.iconSize * 1.18)
      readonly property color inkColor: button.active && button.useActiveColor ? button.activeColor : button.foreground
      width: iconExtent
      height: iconExtent
      scale: button.pressScale
      visible: root.activeSlot > 0

      Shape {
        width: 24
        height: 24
        preferredRendererType: Shape.CurveRenderer
        transform: Scale {
          xScale: die.width / 24
          yScale: die.height / 24
        }

        // Smooth p=4.0 squircle outline
        ShapePath {
          strokeWidth: 1.9
          strokeColor: die.inkColor
          fillColor: "transparent"
          PathSvg {
            path: "M 22.20 12.00 C 22.20 21.27 21.27 22.20 12.00 22.20 C 2.73 22.20 1.80 21.27 1.80 12.00 C 1.80 2.73 2.73 1.80 12.00 1.80 C 21.27 1.80 22.20 2.73 22.20 12.00 Z"
          }
        }

        // Dice pips for workspaces 1-9
        ShapePath {
          strokeWidth: -1
          strokeColor: "transparent"
          fillColor: root.activeSlot >= 1 && root.activeSlot <= 9 ? die.inkColor : "transparent"
          fillRule: ShapePath.WindingFill
          PathSvg {
            path: root.pipPathForSlot(root.activeSlot)
          }
        }

        // Centered "x" for workspace 10 (Super + 0)
        ShapePath {
          strokeWidth: root.activeSlot === 10 ? 2.1 : -1
          strokeColor: root.activeSlot === 10 ? die.inkColor : "transparent"
          fillColor: "transparent"
          capStyle: ShapePath.RoundCap
          PathSvg {
            path: root.activeSlot === 10 ? "M 8.2 8.2 L 15.8 15.8 M 15.8 8.2 L 8.2 15.8" : ""
          }
        }
      }
    }
  }
}
