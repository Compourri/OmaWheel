import QtQuick
import qs.Ui

BarWidget {
  id: root
  moduleName: "oma.wheel"

  // Square in either bar orientation: the icon slot runs along the bar,
  // and the widget fills the bar's thickness across it.
  implicitWidth: root.vertical ? root.barSize : button.implicitWidth
  implicitHeight: root.vertical ? button.implicitHeight : root.barSize

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\ue900"
    fontFamily: "omarchy"
    onPressed: function(button) {
      if (!root.bar) return
      if (button === Qt.RightButton) root.bar.run("xdg-terminal-exec")
      else root.bar.run("omarchy-shell shell toggle oma.wheel '{\"menu\":\"root\"}'")
    }
  }
}
