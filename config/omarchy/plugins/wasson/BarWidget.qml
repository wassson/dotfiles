import QtQuick
import QtQuick.Shapes
import qs.Commons
import qs.Ui
import "WassonPaths.js" as WassonPaths

BarWidget {
  id: root
  moduleName: "wasson"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: vertical ? -1 : Style.bar.iconSlot
    fixedHeight: vertical ? Style.bar.iconSlot : -1

    onPressed: function(mouseButton) {
      if (!root.bar) return
      if (mouseButton === Qt.RightButton) root.bar.run("xdg-terminal-exec")
      else if (!root.bar.shell || typeof root.bar.shell.toggle !== "function" || !root.bar.shell.toggle("omarchy.menu", JSON.stringify({ menu: "root" })))
        root.bar.run("omarchy-shell shell toggle omarchy.menu '{\"menu\":\"root\"}'")
    }

    Item {
      id: icon
      anchors.centerIn: parent
      height: Style.bar.iconSize
      width: height * (WassonPaths.width / WassonPaths.height)
      scale: button.pressScale

      Shape {
        width: WassonPaths.width
        height: WassonPaths.height
        preferredRendererType: Shape.CurveRenderer
        transform: Scale {
          xScale: icon.width / WassonPaths.width
          yScale: icon.height / WassonPaths.height
        }

        ShapePath {
          strokeWidth: -1
          strokeColor: "transparent"
          fillColor: button.active && button.useActiveColor ? button.activeColor : button.foreground
          fillRule: ShapePath.WindingFill
          PathSvg { path: WassonPaths.mark }
        }

        ShapePath {
          strokeWidth: -1
          strokeColor: "transparent"
          fillColor: "#E2735E"
          fillRule: ShapePath.WindingFill
          PathSvg { path: WassonPaths.dot }
        }
      }
    }
  }
}
