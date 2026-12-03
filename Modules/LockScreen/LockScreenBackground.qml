// File: Modules/LockScreen/LockScreenBackground.qml
// =============================================================================
// Flat lock background: a single solid color from the active shell theme.
// No wallpaper, wash, gradient, texture, or screen-corner decoration.
//
// Functions:
//   (declarative component) - no imperative logic
// =============================================================================

import QtQuick
import qs.Commons

Item {
  id: root
  anchors.fill: parent

  required property var screen

  Rectangle {
    anchors.fill: parent
    color: Color.resolveTokenColor(Settings.data.lockScreen.backgroundColorKey)
  }
}
