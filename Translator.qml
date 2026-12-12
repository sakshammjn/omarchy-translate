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
//   Tab          choose the language to translate to
//   Shift+Tab    choose the language to translate from (or detect it)
//   Ctrl+S       swap the two, carrying the translation up to translate back
//   Ctrl+P       pin this pair as the default every popup opens with
//   Ctrl+R       try again after an error
//   Esc          close (or leave a language picker)
//
// Once a pair has been used in a few sessions without being the default,
// the popup offers to pin it (Ctrl+P), or to stop asking (Ctrl+N).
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
  // Which language the picker chooses: "source" or "target".
  property string pickerFor: "target"

  // The saved state (Model.sanitizeState): last pair, pinned default, usage.
  property var appState: Model.emptyState()
  property string sourceCode: Model.autoSource
  property string targetCode: Model.defaultTarget(Commons.I18n.formatLocale)
  readonly property var currentPair: ({ source: sourceCode, target: targetCode })
  readonly property bool pinned: Model.samePair(appState.pinned, currentPair)
  readonly property var swapped: Model.swapPair(currentPair, detectedCode)
  readonly property bool suggestPin: mode === "input" && Model.shouldSuggestPin(appState, currentPair)
  // Pairs already counted this session, so a session counts once per pair.
  property var sessionUsed: ({})

  property string detectedCode: ""
  property string translation: ""
  // What the shown translation was made from, to tell a current one from a stale one.
  property string translatedText: ""
  property string translatedSource: ""
  property string translatedTarget: ""
  property string errorKind: ""
  property string errorMessage: ""
  property bool busy: false
  property bool copyWhenReady: false

  property int requestSerial: 0
  property var currentRequest: null

  property string pickerFilter: ""
  property int pickerIndex: 0
  readonly property var pickerResults: pickerFor === "source"
    ? Model.sourceOptions(pickerFilter, strings.t("source.auto"))
    : Model.filterLanguages(pickerFilter)

  readonly property string pendingText: Model.requestText(input.text)
  readonly property bool upToDate: translation !== "" && translatedText === pendingText
    && translatedSource === sourceCode && translatedTarget === targetCode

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
  readonly property int cardWidth: Math.min(Style.space(660), panel.width - Style.gapsOut * 2)
  readonly property int rowHeight: Style.spacing.popupRowHeight + Style.spacing.sm

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function localPath(relative) {
    return decodeURIComponent(Qt.resolvedUrl(relative).toString().replace(/^file:\/\//, ""))
  }

  function languageLabel(code) {
    return code === Model.autoSource ? strings.t("pair.any") : Model.nativeName(code)
  }

  function pairLabel(pair) {
    return strings.t("pair").arg(root.languageLabel(pair.source)).arg(Model.nativeName(pair.target))
  }

  // ---- Shell contract: summon/hide/toggle land here.

  function open(payloadJson) {
    // The overlay is created fresh for each summon, so read the saved state
    // now (stateFile blocks until it has loaded).
    root.appState = Model.sanitizeState(stateFile.text())
    var pair = Model.initialPair(root.appState, Commons.I18n.formatLocale)
    root.sourceCode = pair.source
    root.targetCode = pair.target
    root.sessionUsed = ({})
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
    root.flushSave()
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // ---- Saving state. Changes in a burst (a pair switch and a usage count)
  //      are written once; a closing popup writes at once.

  function updateState(next) {
    root.appState = next
    saveTimer.restart()
  }

  function flushSave() {
    if (!saveTimer.running) return
    saveTimer.stop()
    root.writeState()
  }

  function writeState() {
    // Detached so a write outlives the overlay closing; the JSON is an
    // argument, never part of the script.
    Quickshell.execDetached(["sh", "-c",
      "mkdir -p -- \"$1\" && printf '%s\\n' \"$2\" > \"$1/state.json.$$\" && mv -f -- \"$1/state.json.$$\" \"$1/state.json\"",
      "sh", root.stateDir, JSON.stringify(root.appState)])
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
    var pending = root.currentRequest
    if (root.busy && pending && pending.requestText === text
        && pending.requestSource === root.sourceCode && pending.requestTarget === root.targetCode) return

    root.requestSerial++
    root.busy = true
    var request = requestComponent.createObject(root, {
      serial: root.requestSerial,
      requestText: text,
      requestSource: root.sourceCode,
      requestTarget: root.targetCode,
      command: [root.translateScript, root.sourceCode, root.targetCode, text]
    })
    root.currentRequest = request
    request.running = true
    watchdog.restart()
  }

  function handleResult(serial, text, source, target, raw) {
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
      root.translatedSource = source
      root.translatedTarget = target
      root.detectedCode = source === Model.autoSource ? result.detected : ""
      root.countUse({ source: source, target: target })
      if (root.copyWhenReady) root.copyAndClose()
    } else {
      root.copyWhenReady = false
      root.translation = ""
      root.translatedText = ""
      root.errorKind = result.errorKind
      root.errorMessage = result.message
    }
  }

  // Counts a pair once per session, the signal behind the pin suggestion.
  function countUse(pair) {
    var key = Model.pairKey(pair)
    if (root.sessionUsed[key]) return
    var used = ({})
    for (var k in root.sessionUsed) used[k] = true
    used[key] = true
    root.sessionUsed = used
    root.updateState(Model.recordUse(root.appState, pair))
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

  // ---- Languages: choosing, swapping, pinning.

  function setPair(source, target) {
    var next = Model.sanitizePair({ source: source, target: target })
    if (!next) return
    var changed = next.source !== root.sourceCode || next.target !== root.targetCode
    root.sourceCode = next.source
    root.targetCode = next.target
    if (!changed) return
    root.detectedCode = ""
    root.updateState(Model.withLast(root.appState, next))
    if (Model.hasText(input.text)) root.translateNow()
  }

  // The translation moves up into the box, so swapping translates it back.
  function swap() {
    var next = root.swapped
    if (!next) return
    var carry = root.upToDate ? root.translation : ""
    root.sourceCode = next.source
    root.targetCode = next.target
    root.detectedCode = ""
    root.updateState(Model.withLast(root.appState, next))
    if (carry) {
      input.text = carry.length > Model.maxInputLength ? carry.slice(0, Model.maxInputLength) : carry
      input.cursorPosition = input.length
    }
    if (Model.hasText(input.text)) root.translateNow()
  }

  function togglePin() {
    root.updateState(Model.withPinned(root.appState, root.pinned ? null : root.currentPair))
  }

  function declinePin() {
    if (root.suggestPin) root.updateState(Model.dismissSuggestion(root.appState, root.currentPair))
  }

  function openPicker(which) {
    root.pickerFor = which
    root.mode = "picker"
    root.pickerFilter = ""
    root.pickerIndex = Math.max(0, root.indexOfCode(root.pickerResults, which === "source" ? root.sourceCode : root.targetCode))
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

  function choose(code) {
    root.closePicker()
    if (root.pickerFor === "source") root.setPair(code, root.targetCode)
    else root.setPair(root.sourceCode, code)
  }

  // ---- Processes and timers.

  Component {
    id: requestComponent

    Process {
      id: request
      property int serial: 0
      property string requestText: ""
      property string requestSource: ""
      property string requestTarget: ""

      stdout: StdioCollector {
        onStreamFinished: {
          root.handleResult(request.serial, request.requestText, request.requestSource, request.requestTarget, text)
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
      root.handleResult(root.requestSerial, "", "", "", "")
      if (stuck) stuck.destroy()
    }
  }

  Timer {
    id: saveTimer
    interval: 200
    onTriggered: root.writeState()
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

  FileView {
    id: stateFile
    path: root.stateDir + "/state.json"
    blockLoading: true
    printErrors: false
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

  // A language chip in the header that opens its picker.
  component LanguageButton: Rectangle {
    id: chip
    property string label: ""
    property bool active: false
    property string tooltip: ""
    signal clicked()

    width: chipRow.implicitWidth + Style.spacing.controlPaddingX * 2
    height: chipRow.implicitHeight + Style.spacing.xs * 2
    radius: Style.cornerRadius
    color: chip.active || chipMouse.containsMouse ? root.selectedBackground : root.faint

    Row {
      id: chipRow
      anchors.centerIn: parent
      spacing: Style.spacing.sm

      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: chip.label
        color: chip.active ? root.accent : root.foreground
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
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.clicked()
    }

    PanelToolTip {
      visible: chipMouse.containsMouse
      text: chip.tooltip
      fontFamily: root.fontFamily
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

        // ---- Header: from, swap, to, pin.
        Item {
          width: parent.width
          height: Math.max(titleRow.implicitHeight, pairRow.implicitHeight)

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
            id: pairRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.sm

            LanguageButton {
              anchors.verticalCenter: parent.verticalCenter
              label: root.sourceCode !== Model.autoSource ? Model.nativeName(root.sourceCode)
                : root.detectedCode ? strings.t("source.detected").arg(Model.nativeName(root.detectedCode))
                : strings.t("source.auto")
              active: root.mode === "picker" && root.pickerFor === "source"
              tooltip: strings.t("source.change")
              onClicked: root.mode === "picker" && root.pickerFor === "source" ? root.closePicker() : root.openPicker("source")
            }

            PanelActionButton {
              anchors.verticalCenter: parent.verticalCenter
              iconText: "\u{F04E1}" // md-swap-horizontal
              tooltipText: strings.t("swap.tooltip")
              foreground: root.foreground
              fontFamily: root.fontFamily
              enabled: root.swapped !== null
              onClicked: root.swap()
            }

            LanguageButton {
              anchors.verticalCenter: parent.verticalCenter
              label: Model.nativeName(root.targetCode)
              active: root.mode === "picker" && root.pickerFor === "target"
              tooltip: strings.t("target.change")
              onClicked: root.mode === "picker" && root.pickerFor === "target" ? root.closePicker() : root.openPicker("target")
            }

            PanelActionButton {
              anchors.verticalCenter: parent.verticalCenter
              iconText: root.pinned ? "\u{F0403}" : "\u{F0931}" // md-pin / md-pin-outline
              tooltipText: root.pinned ? strings.t("pin.unpinTooltip").arg(root.pairLabel(root.currentPair))
                : strings.t("pin.pinTooltip").arg(root.pairLabel(root.currentPair))
              foreground: root.pinned ? root.accent : root.dim
              fontFamily: root.fontFamily
              onClicked: root.togglePin()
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
              var ctrl = event.modifiers === Qt.ControlModifier
              if (event.key === Qt.Key_Escape) {
                root.dismiss()
              } else if (enter && !(event.modifiers & Qt.ShiftModifier)) {
                root.activate()
              } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                root.openPicker("source")
              } else if (event.key === Qt.Key_Tab) {
                root.openPicker("target")
              } else if (ctrl && event.key === Qt.Key_S) {
                root.swap()
              } else if (ctrl && event.key === Qt.Key_P) {
                root.togglePin()
              } else if (ctrl && event.key === Qt.Key_N && root.suggestPin) {
                root.declinePin()
              } else if (ctrl && event.key === Qt.Key_R) {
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

        // ---- Offer to pin a pair the user keeps coming back to.
        Rectangle {
          visible: root.suggestPin
          width: parent.width
          height: suggestion.implicitHeight + Style.spacing.md * 2
          radius: Style.cornerRadius
          color: root.selectedBackground

          Flow {
            id: suggestion
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.spacing.controlPaddingX
            anchors.rightMargin: Style.spacing.controlPaddingX
            spacing: Style.spacing.xl

            Row {
              spacing: Style.spacing.md

              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u{F0403}" // md-pin
                color: root.accent
                font.pixelSize: Style.font.body
              }

              Label {
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("pin.suggest").arg(root.pairLabel(root.currentPair))
                font.pixelSize: Style.font.bodySmall
              }
            }

            KeyHint { keys: "Ctrl+P"; label: strings.t("hint.pin") }
            KeyHint { keys: "Ctrl+N"; label: strings.t("hint.notNow") }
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
              text: root.pickerFilter
                || (root.pickerFor === "source" ? strings.t("picker.placeholderSource") : strings.t("picker.placeholderTarget"))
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
                if (choice) root.choose(choice.code)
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
              id: row
              required property int index
              required property var modelData
              readonly property bool current: index === root.pickerIndex
              readonly property bool chosen: modelData.code === (root.pickerFor === "source" ? root.sourceCode : root.targetCode)
              readonly property bool isAuto: modelData.code === Model.autoSource

              width: pickerList.width
              height: root.rowHeight
              radius: Style.cornerRadius
              color: current ? root.selectedBackground : "transparent"

              Label {
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.native
                color: row.current ? root.accent : root.foreground
                font.pixelSize: Style.font.title
                font.bold: row.chosen
              }

              Label {
                visible: !row.isAuto
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.controlPaddingX
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.name === row.modelData.native ? row.modelData.code
                  : row.modelData.name + "  ·  " + row.modelData.code
                color: root.dim
                font.pixelSize: Style.font.bodySmall
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.pickerIndex = row.index
                onClicked: root.choose(row.modelData.code)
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
          KeyHint { visible: root.mode === "input"; keys: "Shift+Tab"; label: strings.t("hint.from") }
          KeyHint { visible: root.mode === "input"; keys: "Tab"; label: strings.t("hint.to") }
          KeyHint { visible: root.mode === "input" && root.swapped !== null; keys: "Ctrl+S"; label: strings.t("hint.swap") }
          KeyHint { visible: root.mode === "input" && !root.suggestPin; keys: "Ctrl+P"; label: root.pinned ? strings.t("hint.unpin") : strings.t("hint.pin") }
          KeyHint { visible: root.mode === "input" && root.errorKind !== ""; keys: "Ctrl+R"; label: strings.t("hint.retry") }
          KeyHint { visible: root.mode === "picker"; keys: "Enter"; label: strings.t("hint.choose") }
          KeyHint { keys: "Esc"; label: root.mode === "picker" ? strings.t("hint.back") : strings.t("hint.close") }
        }
      }
    }
  }
}
