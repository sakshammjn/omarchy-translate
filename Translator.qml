import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls as QQC
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// A keyboard-driven translator: type (or arrive with a selection already
// filled in), and the translation follows below, 400 ms after the last key.
//
//   Enter        copy the translation and close
//   Shift+Enter  new line
//   Tab          pick the target language (type to filter, Enter to choose)
//   Ctrl+R       try again after an error
//   Esc          close (or leave the language picker)
//
// The work happens in bin/translate, which picks a backend from
// bin/backends/; this file only ever reads its OK/ERR stream.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  readonly property string pluginId: (manifest && manifest.id) || "saksham.translator"
  readonly property string translateScript: localPath("bin/translate")
  readonly property string prefillScript: localPath("bin/prefill")
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/omarchy-translator"

  property bool opened: false
  // "input" while typing, "picker" while choosing a language.
  property string mode: "input"

  property string targetCode: Model.defaultTarget(Commons.I18n.formatLocale)
  property string detectedCode: ""
  property string translation: ""
  // What the shown translation was made from, to tell a current one from a stale one.
  property string translatedText: ""
  property string translatedTarget: ""
  property string errorKind: ""
  property string errorMessage: ""
  property bool busy: false
  property bool copyWhenReady: false

  property int requestSerial: 0
  property var currentRequest: null

  property string pickerFilter: ""
  property int pickerIndex: 0
  readonly property var pickerResults: Model.filterLanguages(pickerFilter)

  readonly property string pendingText: Model.requestText(input.text)
  readonly property bool upToDate: translation !== "" && translatedText === pendingText && translatedTarget === targetCode

  // The menu surface tokens, as the emoji and clipboard overlays use, so a
  // theme that styles the menu styles this too.
  readonly property color background: Commons.Color.menu.background
  readonly property color foreground: Commons.Color.menu.text
  readonly property color dim: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.58)
  readonly property color faint: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.12)
  readonly property color accent: Commons.Color.menu.selectedText
  readonly property color selectedBackground: Commons.Color.menu.selectedBackground
  readonly property var borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
  readonly property string fontFamily: Style.font.menuFamily
  readonly property int pad: Style.spacing.panelPadding
  readonly property int gap: Style.spacing.lg
  readonly property int cardWidth: Math.min(Style.space(620), panel.width - Style.gapsOut * 2)
  readonly property int rowHeight: Style.spacing.popupRowHeight + Style.spacing.sm

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function localPath(relative) {
    return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""))
  }

  // ---- Shell contract: summon/hide/toggle land here.

  function open(payloadJson) {
    root.opened = true
    root.mode = "input"
    root.copyWhenReady = false
    root.errorKind = ""
    root.pickerFilter = ""
    input.text = ""
    root.clearTranslation()
    prefillProc.running = true
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function close() {
    root.opened = false
    debounce.stop()
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // ---- Translating.

  function clearTranslation() {
    root.requestSerial++
    root.busy = false
    root.translation = ""
    root.translatedText = ""
    root.detectedCode = ""
    watchdog.stop()
  }

  function scheduleTranslation() {
    if (!Model.hasText(input.text)) {
      debounce.stop()
      root.errorKind = ""
      root.clearTranslation()
      return
    }
    debounce.restart()
  }

  function translateNow() {
    debounce.stop()
    var text = root.pendingText
    if (!text) { root.clearTranslation(); return }
    if (root.upToDate) { if (root.copyWhenReady) root.copyAndClose(); return }
    // Already asking for exactly this: wait for that answer rather than ask twice.
    if (root.busy && root.currentRequest && root.currentRequest.requestText === text
        && root.currentRequest.requestTarget === root.targetCode) return

    root.requestSerial++
    root.busy = true
    var request = requestComponent.createObject(root, {
      serial: root.requestSerial,
      requestText: text,
      requestTarget: root.targetCode,
      command: [root.translateScript, root.targetCode, text]
    })
    root.currentRequest = request
    request.running = true
    watchdog.restart()
  }

  function handleResult(serial, text, target, raw) {
    // A newer request has been made since; its answer is the one to show.
    if (serial !== root.requestSerial) return
    root.busy = false
    root.currentRequest = null
    watchdog.stop()

    var result = Model.parseResult(raw)
    if (result.ok) {
      root.errorKind = ""
      root.translation = result.translation
      root.translatedText = text
      root.translatedTarget = target
      root.detectedCode = result.detected
      if (root.copyWhenReady) root.copyAndClose()
    } else {
      root.copyWhenReady = false
      root.translation = ""
      root.translatedText = ""
      root.errorKind = result.errorKind
      root.errorMessage = result.message
    }
  }

  function retry() {
    root.translatedText = ""
    root.translateNow()
  }

  // Enter: copy what is shown if it is current; otherwise translate now and
  // copy the moment the answer arrives.
  function activate() {
    if (!Model.hasText(input.text)) return
    if (root.upToDate) { root.copyAndClose(); return }
    root.copyWhenReady = true
    root.translateNow()
  }

  function copyAndClose() {
    var text = root.translation
    root.copyWhenReady = false
    if (!text) return
    Quickshell.execDetached(["wl-copy", "--", text])
    root.dismiss()
  }

  // ---- Target language.

  function openPicker() {
    root.mode = "picker"
    root.pickerFilter = ""
    root.pickerIndex = Math.max(0, root.indexOfCode(root.pickerResults, root.targetCode))
    Qt.callLater(function() {
      pickerKeys.forceActiveFocus()
      pickerList.positionViewAtIndex(root.pickerIndex, ListView.Center)
    })
  }

  function closePicker() {
    root.mode = "input"
    Qt.callLater(function() { input.forceActiveFocus() })
  }

  function indexOfCode(list, code) {
    for (var i = 0; i < list.length; i++) if (list[i].code === code) return i
    return -1
  }

  function setPickerFilter(text) {
    root.pickerFilter = text
    root.pickerIndex = 0
    pickerList.positionViewAtBeginning()
  }

  function movePicker(delta) {
    var count = root.pickerResults.length
    if (count === 0) return
    root.pickerIndex = Math.max(0, Math.min(count - 1, root.pickerIndex + delta))
    pickerList.positionViewAtIndex(root.pickerIndex, ListView.Contain)
  }

  function chooseTarget(code) {
    var next = Model.normalizeCode(code)
    if (!next) return
    root.closePicker()
    if (next === root.targetCode) return
    root.targetCode = next
    saveTarget.command = ["sh", "-c", "mkdir -p -- \"$1\" && printf '%s\\n' \"$2\" > \"$1/target\"", "sh", root.stateDir, next]
    saveTarget.running = true
    if (Model.hasText(input.text)) root.translateNow()
  }

  // ---- Processes and timers.

  Component {
    id: requestComponent

    Process {
      id: request
      property int serial: 0
      property string requestText: ""
      property string requestTarget: ""

      stdout: StdioCollector {
        onStreamFinished: {
          root.handleResult(request.serial, request.requestText, request.requestTarget, text)
          Qt.callLater(request.destroy)
        }
      }
    }
  }

  // Each keystroke restarts this, so only a pause in typing sends a request.
  Timer {
    id: debounce
    interval: 400
    onTriggered: root.translateNow()
  }

  // The backend gives up after about 13 seconds; this catches a script that
  // never answers at all, so the popup never sits on "Translating…".
  Timer {
    id: watchdog
    interval: 16000
    onTriggered: {
      var stuck = root.currentRequest
      root.handleResult(root.requestSerial, "", "", "")
      if (stuck) stuck.destroy()
    }
  }

  Process {
    id: prefillProc
    command: [root.prefillScript, String(Model.maxInputLength * 4)]
    stdout: StdioCollector {
      onStreamFinished: {
        // Only fill an empty box: anything typed meanwhile wins.
        if (!root.opened || input.text !== "" || !Model.hasText(text)) return
        input.text = text.length > Model.maxInputLength ? text.slice(0, Model.maxInputLength) : text
        input.selectAll()
        root.translateNow()
      }
    }
  }

  Process { id: saveTarget }

  // The last target picked, kept across sessions.
  FileView {
    path: root.stateDir + "/target"
    printErrors: false
    onLoaded: {
      var saved = Model.normalizeCode(text().trim())
      if (saved) root.targetCode = saved
    }
  }

  // ---- The popup.

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
  }

  component KeyHint: Row {
    id: hint
    property string keys: ""
    property string label: ""
    spacing: Style.spacing.sm

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: keyText.implicitWidth + Style.spacing.md * 2
      height: keyText.implicitHeight + Style.spacing.xxs * 2
      radius: Style.cornerRadius
      color: root.faint

      Label {
        id: keyText
        anchors.centerIn: parent
        text: hint.keys
        font.pixelSize: Style.font.caption
      }
    }

    Label {
      anchors.verticalCenter: parent.verticalCenter
      text: hint.label
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-translator"

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.menu.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: column.implicitHeight + card.contentTopInset + card.contentBottomInset
      // Pinned near the top rather than centred, so the card grows downward
      // as text arrives instead of jumping up and down.
      x: Math.round((panel.width - width) / 2)
      y: Math.round(panel.height * 0.2)
      radius: Style.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: root.pad

      MouseArea { anchors.fill: parent; onClicked: {} }

      Column {
        id: column
        x: card.contentLeftInset
        y: card.contentTopInset
        width: card.width - card.contentLeftInset - card.contentRightInset
        spacing: root.gap

        // ---- Header: what we translate from, and to.
        Item {
          width: parent.width
          height: Math.max(titleRow.implicitHeight, targetButton.height)

          Row {
            id: titleRow
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.md

            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: "\u{F05CA}" // md-translate
              color: root.accent
              font.pixelSize: Style.font.iconLarge
            }

            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("title").toUpperCase()
              color: root.dim
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1
              font.bold: true
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.md

            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: root.detectedCode
                ? strings.t("source.detected").arg(Model.nativeName(root.detectedCode))
                : strings.t("source.auto")
              color: root.dim
              font.pixelSize: Style.font.bodySmall
            }

            Label {
              anchors.verticalCenter: parent.verticalCenter
              // Points along the reading direction.
              text: Commons.I18n.rightToLeft ? "\u{F004D}" : "\u{F0054}" // md-arrow-left / right
              color: root.dim
              font.pixelSize: Style.font.bodySmall
            }

            Rectangle {
              id: targetButton
              anchors.verticalCenter: parent.verticalCenter
              width: targetRow.implicitWidth + Style.spacing.controlPaddingX * 2
              height: targetRow.implicitHeight + Style.spacing.xs * 2
              radius: Style.cornerRadius
              color: root.mode === "picker" || targetMouse.containsMouse ? root.selectedBackground : root.faint

              Row {
                id: targetRow
                anchors.centerIn: parent
                spacing: Style.spacing.sm

                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  text: Model.nativeName(root.targetCode)
                  color: root.mode === "picker" ? root.accent : root.foreground
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }

                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "\u{F0140}" // md-chevron-down
                  color: root.dim
                  font.pixelSize: Style.font.bodySmall
                }
              }

              MouseArea {
                id: targetMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.mode === "picker" ? root.closePicker() : root.openPicker()
              }

              PanelToolTip {
                visible: targetMouse.containsMouse
                text: strings.t("target.change")
                fontFamily: root.fontFamily
              }
            }
          }
        }

        // ---- Input.
        QQC.ScrollView {
          id: inputScroll
          visible: root.mode === "input"
          width: parent.width
          height: Math.min(Math.max(input.implicitHeight, Style.space(56)), Style.space(150))
          QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

          QQC.TextArea {
            id: input
            objectName: "translatorInput"
            textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap
            placeholderText: strings.t("placeholder")
            placeholderTextColor: root.dim
            color: root.foreground
            selectionColor: Style.selectionFillFor(root.foreground, Commons.Color.accent)
            selectedTextColor: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            leftPadding: Style.spacing.controlPaddingX
            rightPadding: Style.spacing.controlPaddingX
            topPadding: Style.spacing.inputPaddingY
            bottomPadding: Style.spacing.inputPaddingY
            background: BorderSurface {
              color: Style.controlFill(input.activeFocus, input.hovered, root.foreground, Commons.Color.accent)
              borderSpec: Border.controlSpec(input.activeFocus ? "focus" : "normal", root.foreground, Commons.Color.accent)
              radius: Style.cornerRadius
            }

            onTextChanged: if (root.opened) root.scheduleTranslation()

            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) {
              var enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
              if (event.key === Qt.Key_Escape) {
                root.dismiss()
              } else if (enter && !(event.modifiers & Qt.ShiftModifier)) {
                root.activate()
              } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                root.openPicker()
              } else if (event.key === Qt.Key_R && event.modifiers === Qt.ControlModifier) {
                root.retry()
              } else {
                return
              }
              event.accepted = true
            }
          }
        }

        // ---- Result: the translation, an error, or a hint.
        Item {
          visible: root.mode === "input"
          width: parent.width
          height: Math.max(Style.space(56), resultBody.height)

          Item {
            id: resultBody
            width: parent.width
            height: root.errorKind ? errorBlock.implicitHeight
              : (root.translation ? Math.min(translationText.implicitHeight, Style.space(220)) : placeholder.implicitHeight)

            Flickable {
              visible: !root.errorKind && root.translation !== ""
              anchors.fill: parent
              contentHeight: translationText.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              interactive: contentHeight > height

              TextEdit {
                id: translationText
                objectName: "translatorResult"
                width: parent.width
                leftPadding: Style.spacing.controlPaddingX
                rightPadding: Style.spacing.controlPaddingX
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                text: root.translation
                color: root.foreground
                selectionColor: Style.selectionFillFor(root.foreground, Commons.Color.accent)
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                // A translation that no longer matches the text above dims
                // until the new one lands, rather than vanishing and leaving a hole.
                opacity: root.upToDate ? 1 : 0.5
                Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
              }
            }

            Label {
              id: placeholder
              visible: !root.errorKind && root.translation === ""
              width: parent.width
              leftPadding: Style.spacing.controlPaddingX
              rightPadding: Style.spacing.controlPaddingX
              wrapMode: Text.Wrap
              text: root.busy ? strings.t("status.translating") : strings.t("status.empty")
              color: root.dim
              font.pixelSize: Style.font.title
            }

            Row {
              id: errorBlock
              visible: root.errorKind !== ""
              width: parent.width
              leftPadding: Style.spacing.controlPaddingX
              spacing: Style.spacing.xl

              Label {
                id: errorIcon
                text: root.errorKind === "offline" ? "\u{F05AA}"   // md-wifi-off
                  : root.errorKind === "missing" ? "\u{F03D7}"     // md-package-variant-closed
                  : "\u{F05D6}"                                    // md-alert-circle-outline
                color: Commons.Color.urgent
                font.pixelSize: Style.font.display
              }

              Column {
                width: errorBlock.width - errorIcon.width - errorBlock.spacing - errorBlock.leftPadding
                spacing: Style.spacing.xs

                Label {
                  width: parent.width
                  wrapMode: Text.Wrap
                  text: root.errorKind === "offline" ? strings.t("error.offline")
                    : root.errorKind === "missing" ? strings.t("error.missing")
                    : strings.t("error.failed")
                  color: Commons.Color.urgent
                  font.pixelSize: Style.font.title
                  font.bold: true
                }

                Label {
                  width: parent.width
                  wrapMode: Text.Wrap
                  // Backend messages are diagnostics, and stay in English.
                  text: root.errorKind === "offline" ? strings.t("error.offlineDetail") : root.errorMessage
                  color: root.dim
                  font.pixelSize: Style.font.bodySmall
                }
              }
            }
          }
        }

        // ---- Language picker.
        Column {
          visible: root.mode === "picker"
          width: parent.width
          spacing: Style.spacing.md

          Item {
            id: pickerKeys
            width: parent.width
            height: filterText.implicitHeight + Style.spacing.inputPaddingY * 2
            focus: root.mode === "picker"

            Rectangle {
              anchors.fill: parent
              radius: Style.cornerRadius
              color: Style.controlFill(true, false, root.foreground, Commons.Color.accent)
            }

            Label {
              id: filterText
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.leftMargin: Style.spacing.controlPaddingX
              anchors.rightMargin: Style.spacing.controlPaddingX
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              text: root.pickerFilter || strings.t("picker.placeholder")
              color: root.pickerFilter ? root.foreground : root.dim
              font.pixelSize: Style.font.heading
            }

            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) {
              var key = event.key
              if (key === Qt.Key_Escape || key === Qt.Key_Tab || key === Qt.Key_Backtab) {
                root.closePicker()
              } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
                var choice = root.pickerResults[root.pickerIndex]
                if (choice) root.chooseTarget(choice.code)
              } else if (key === Qt.Key_Up) {
                root.movePicker(-1)
              } else if (key === Qt.Key_Down) {
                root.movePicker(1)
              } else if (key === Qt.Key_PageUp) {
                root.movePicker(-6)
              } else if (key === Qt.Key_PageDown) {
                root.movePicker(6)
              } else if (Util.editsFilter(event, root.pickerFilter)) {
                root.setPickerFilter(Util.editedFilter(event, root.pickerFilter))
              } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32
                         && event.text.charCodeAt(0) !== 127 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                root.setPickerFilter(root.pickerFilter + event.text)
              } else {
                return
              }
              event.accepted = true
            }
          }

          ListView {
            id: pickerList
            width: parent.width
            height: root.rowHeight * 7
            clip: true
            model: root.pickerResults
            boundsBehavior: Flickable.StopAtBounds
            currentIndex: root.pickerIndex

            delegate: Rectangle {
              required property int index
              required property var modelData
              readonly property bool current: index === root.pickerIndex

              width: pickerList.width
              height: root.rowHeight
              radius: Style.cornerRadius
              color: current ? root.selectedBackground : "transparent"

              Label {
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                text: parent.modelData.native
                color: parent.current ? root.accent : root.foreground
                font.pixelSize: Style.font.title
                font.bold: parent.modelData.code === root.targetCode
              }

              Label {
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                text: parent.modelData.name === parent.modelData.native ? parent.modelData.code
                  : parent.modelData.name + "  ·  " + parent.modelData.code
                color: root.dim
                font.pixelSize: Style.font.bodySmall
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.pickerIndex = parent.index
                onClicked: root.chooseTarget(parent.modelData.code)
              }
            }

            Label {
              anchors.centerIn: parent
              visible: root.pickerResults.length === 0
              text: strings.t("picker.noMatches").arg(root.pickerFilter)
              color: root.dim
              font.pixelSize: Style.font.title
            }
          }
        }

        Rectangle {
          width: parent.width
          height: Style.spacing.hairline
          color: root.faint
        }

        // ---- Keys.
        Flow {
          width: parent.width
          spacing: Style.spacing.xl

          KeyHint { visible: root.mode === "input"; keys: "Enter"; label: strings.t("hint.copy") }
          KeyHint { visible: root.mode === "input"; keys: "Shift+Enter"; label: strings.t("hint.newLine") }
          KeyHint { visible: root.mode === "input"; keys: "Tab"; label: strings.t("hint.language") }
          KeyHint { visible: root.mode === "input" && root.errorKind !== ""; keys: "Ctrl+R"; label: strings.t("hint.retry") }
          KeyHint { visible: root.mode === "picker"; keys: "Enter"; label: strings.t("hint.choose") }
          KeyHint { keys: "Esc"; label: root.mode === "picker" ? strings.t("hint.back") : strings.t("hint.close") }
        }
      }
    }
  }
}
