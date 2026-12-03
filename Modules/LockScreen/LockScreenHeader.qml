// File: Modules/LockScreen/LockScreenHeader.qml
// =============================================================================
// Flat typographic lock clock. The hour dominates on the left; minutes and
// seconds form a smaller stacked column on the right, separated by a solid dot.
// Date sits directly beneath the whole composition. Clock and date typography
// are bound to independent settings so they never change together.
//
// Functions:
//   (declarative component) - no imperative logic
// =============================================================================

import QtQuick
import Quickshell
import qs.Commons
import qs.Widgets

Item {
  id: root

  readonly property string clockFamily: Settings.data.lockScreen.clockFontFamily || Settings.data.ui.fontDefault
  readonly property string dateFamily: Settings.data.lockScreen.dateFontFamily || Settings.data.ui.fontDefault
  readonly property color foreground: Color.resolveTokenColor(Settings.data.lockScreen.foregroundColorKey)

  readonly property int hourFontSize: Math.max(12, Settings.data.lockScreen.clockFontSize)
  readonly property int minuteFontSize: Math.max(8, Math.round(hourFontSize * 0.38))
  readonly property int secondsFontSize: Math.max(7, Math.round(hourFontSize * 0.2))
  readonly property real digitSpacing: Math.max(2, Math.round(8 * Style.uiScaleRatio))
  readonly property real dateSpacing: Math.max(0, Math.round(Settings.data.lockScreen.clockDateSpacing * Style.uiScaleRatio))

  // Timer-driven properties avoid repainting on every animation frame.
  property date currentTime: new Date()
  property date currentDate: new Date()

  Timer {
    interval: 1000
    running: true
    repeat: true
    onTriggered: root.currentTime = new Date()
  }

  Timer {
    interval: 60000
    running: true
    repeat: true
    onTriggered: root.currentDate = new Date()
  }

  readonly property string dateLine: {
    var dateString = Qt.locale().toString(root.currentDate, "dddd, MMMM d, yyyy");
    return dateString.charAt(0).toUpperCase() + dateString.slice(1);
  }

  readonly property string hourText: Qt.locale().toString(root.currentTime, "HH")
  readonly property string minuteText: Qt.locale().toString(root.currentTime, "mm")
  readonly property string secondsText: Qt.locale().toString(root.currentTime, "ss")

  width: Math.max(clockRow.width, dateText.implicitWidth)
  height: clockRow.height + root.dateSpacing + dateText.height

  // --- Asymmetric clock: hour | dot | stacked minute and second ---
  Item {
    id: clockRow

    width: hourText.width + root.digitSpacing + separator.width + root.digitSpacing + secondaryColumn.width
    height: Math.max(hourText.height, secondaryColumn.height)

    NText {
      id: hourText

      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: root.hourText
      family: root.clockFamily
      pointSize: root.hourFontSize
      font.weight: Settings.data.lockScreen.clockFontWeight
      color: root.foreground
      elide: Text.ElideNone
    }

    // Solid circular separator — the only curved element in the composition.
    Rectangle {
      id: separator

      width: Math.max(6, Math.round(10 * Style.uiScaleRatio))
      height: width
      radius: width / 2
      anchors.left: hourText.right
      anchors.leftMargin: root.digitSpacing
      anchors.verticalCenter: hourText.verticalCenter
      color: root.foreground
    }

    Column {
      id: secondaryColumn

      width: minuteText.width
      anchors.left: separator.right
      anchors.leftMargin: root.digitSpacing
      anchors.top: parent.top
      anchors.topMargin: Math.round(6 * Style.uiScaleRatio)
      spacing: 0

      NText {
        id: minuteText

        width: secondaryColumn.width
        text: root.minuteText
        family: root.clockFamily
        pointSize: root.minuteFontSize
        font.weight: Settings.data.lockScreen.clockFontWeight
        color: root.foreground
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideNone
      }

      // Thin rule under the minutes, mirroring the example composition.
      Rectangle {
        width: minuteText.width
        height: Style.borderS
        color: root.foreground
      }

      NText {
        id: secondsText

        width: secondaryColumn.width
        text: root.secondsText
        family: root.clockFamily
        pointSize: root.secondsFontSize
        font.weight: Settings.data.lockScreen.clockFontWeight
        color: root.foreground
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideNone
      }
    }
  }

  NText {
    id: dateText

    anchors.top: clockRow.bottom
    anchors.topMargin: root.dateSpacing
    anchors.horizontalCenter: parent.horizontalCenter
    text: root.dateLine
    family: root.dateFamily
    pointSize: Settings.data.lockScreen.dateFontSize
    font.weight: Settings.data.lockScreen.dateFontWeight
    color: root.foreground
    elide: Text.ElideNone
  }
}
