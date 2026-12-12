import QtQuick
import qs.Commons
import qs.Ui

// An optional bar button for the translator. The popup itself is the
// overlay in Translator.qml, opened by the Hyprland keybind; this only
// gives the mouse a way in.
BarWidget {
  id: root
  moduleName: "saksham.translator"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F05CA}" // md-translate
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (root.bar) root.bar.run("omarchy-shell shell toggle saksham.translator")
    }
  }
}
