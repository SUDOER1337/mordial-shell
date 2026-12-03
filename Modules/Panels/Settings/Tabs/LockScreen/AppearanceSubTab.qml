// File: Modules/Panels/Settings/Tabs/LockScreen/AppearanceSubTab.qml
// =============================================================================
// Lock screen appearance settings for the flat typographic composition.
// Clock and date typography are separate controls: changing one never changes
// the other. Fonts are chosen from the installed-font list.
//
// Functions:
//   (declarative component) - no imperative logic
// =============================================================================

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Services.System
import qs.Widgets

ColumnLayout {
  id: root
  spacing: Style.marginL

  ListModel {
    id: fontWeightModel

    ListElement {
      key: "400"
      name: "Regular"
    }
    ListElement {
      key: "500"
      name: "Medium"
    }
    ListElement {
      key: "600"
      name: "SemiBold"
    }
    ListElement {
      key: "700"
      name: "Bold"
    }
    ListElement {
      key: "800"
      name: "ExtraBold"
    }
    ListElement {
      key: "900"
      name: "Black"
    }
  }

  ListModel {
    id: backgroundTokenModel

    ListElement {
      key: "surface"
      name: "Surface"
    }
    ListElement {
      key: "background"
      name: "Background"
    }
    ListElement {
      key: "surfaceContainerLow"
      name: "Surface container low"
    }
    ListElement {
      key: "surfaceContainer"
      name: "Surface container"
    }
    ListElement {
      key: "surfaceContainerHigh"
      name: "Surface container high"
    }
    ListElement {
      key: "primaryContainer"
      name: "Primary container"
    }
    ListElement {
      key: "secondaryContainer"
      name: "Secondary container"
    }
    ListElement {
      key: "tertiaryContainer"
      name: "Tertiary container"
    }
    ListElement {
      key: "errorContainer"
      name: "Error container"
    }
  }

  ListModel {
    id: foregroundTokenModel

    ListElement {
      key: "onSurface"
      name: "On surface"
    }
    ListElement {
      key: "onBackground"
      name: "On background"
    }
    ListElement {
      key: "onSurfaceVariant"
      name: "On surface variant"
    }
    ListElement {
      key: "primary"
      name: "Primary"
    }
    ListElement {
      key: "onPrimary"
      name: "On primary"
    }
    ListElement {
      key: "secondary"
      name: "Secondary"
    }
    ListElement {
      key: "tertiary"
      name: "Tertiary"
    }
    ListElement {
      key: "error"
      name: "Error"
    }
  }

  NHeader {
    Layout.fillWidth: true
    label: "Typography"
    description: "Clock and date use independent font, size, and weight settings."
  }

  NSearchableComboBox {
    Layout.fillWidth: true
    label: "Clock font"
    description: "Font family used for the hour, minutes, and seconds."
    model: FontService.availableFonts
    currentKey: Settings.data.lockScreen.clockFontFamily
    placeholder: "System default"
    searchPlaceholder: "Search installed fonts..."
    popupHeight: 420
    minimumWidth: 300
    defaultValue: Settings.getDefaultValue("lockScreen.clockFontFamily")
    onSelected: key => Settings.data.lockScreen.clockFontFamily = key
  }

  NSearchableComboBox {
    Layout.fillWidth: true
    label: "Date font"
    description: "Font family used only for the date line."
    model: FontService.availableFonts
    currentKey: Settings.data.lockScreen.dateFontFamily
    placeholder: "System default"
    searchPlaceholder: "Search installed fonts..."
    popupHeight: 420
    minimumWidth: 300
    defaultValue: Settings.getDefaultValue("lockScreen.dateFontFamily")
    onSelected: key => Settings.data.lockScreen.dateFontFamily = key
  }

  NSpinBox {
    Layout.fillWidth: true
    label: "Clock font size"
    description: "Base size for the hour; minutes and seconds scale from it."
    value: Settings.data.lockScreen.clockFontSize
    from: 24
    to: 240
    stepSize: 2
    defaultValue: Settings.getDefaultValue("lockScreen.clockFontSize")
    onValueChanged: Settings.data.lockScreen.clockFontSize = value
  }

  NSpinBox {
    Layout.fillWidth: true
    label: "Date font size"
    description: "Size of the date line beneath the clock."
    value: Settings.data.lockScreen.dateFontSize
    from: 8
    to: 72
    stepSize: 1
    defaultValue: Settings.getDefaultValue("lockScreen.dateFontSize")
    onValueChanged: Settings.data.lockScreen.dateFontSize = value
  }

  NComboBox {
    Layout.fillWidth: true
    label: "Clock font weight"
    description: "Weight used for all clock digits."
    model: fontWeightModel
    currentKey: String(Settings.data.lockScreen.clockFontWeight)
    defaultValue: String(Settings.getDefaultValue("lockScreen.clockFontWeight"))
    onSelected: key => Settings.data.lockScreen.clockFontWeight = parseInt(key, 10)
  }

  NComboBox {
    Layout.fillWidth: true
    label: "Date font weight"
    description: "Weight used only for the date line."
    model: fontWeightModel
    currentKey: String(Settings.data.lockScreen.dateFontWeight)
    defaultValue: String(Settings.getDefaultValue("lockScreen.dateFontWeight"))
    onSelected: key => Settings.data.lockScreen.dateFontWeight = parseInt(key, 10)
  }

  NDivider {
    Layout.fillWidth: true
  }

  NHeader {
    Layout.fillWidth: true
    label: "Layout"
    description: "Spacing and vertical placement of the centered clock composition."
  }

  NSpinBox {
    Layout.fillWidth: true
    label: "Clock/date spacing"
    description: "Gap between the clock digits and the date line."
    value: Settings.data.lockScreen.clockDateSpacing
    from: 0
    to: 80
    stepSize: 2
    defaultValue: Settings.getDefaultValue("lockScreen.clockDateSpacing")
    onValueChanged: Settings.data.lockScreen.clockDateSpacing = value
  }

  NSpinBox {
    Layout.fillWidth: true
    label: "Clock positioning"
    description: "Vertical offset from screen center, in scaled pixels."
    value: Settings.data.lockScreen.verticalOffset
    from: -400
    to: 400
    stepSize: 10
    defaultValue: Settings.getDefaultValue("lockScreen.verticalOffset")
    onValueChanged: Settings.data.lockScreen.verticalOffset = value
  }

  NDivider {
    Layout.fillWidth: true
  }

  NHeader {
    Layout.fillWidth: true
    label: "Colors"
    description: "Both colors come from the active shell color scheme."
  }

  NComboBox {
    Layout.fillWidth: true
    label: "Background color"
    description: "Solid color token used for the whole lock surface."
    model: backgroundTokenModel
    currentKey: Settings.data.lockScreen.backgroundColorKey
    defaultValue: Settings.getDefaultValue("lockScreen.backgroundColorKey")
    onSelected: key => Settings.data.lockScreen.backgroundColorKey = key
  }

  NComboBox {
    Layout.fillWidth: true
    label: "Foreground color"
    description: "Color token used for the clock, date, and input text."
    model: foregroundTokenModel
    currentKey: Settings.data.lockScreen.foregroundColorKey
    defaultValue: Settings.getDefaultValue("lockScreen.foregroundColorKey")
    onSelected: key => Settings.data.lockScreen.foregroundColorKey = key
  }

  NDivider {
    Layout.fillWidth: true
  }

  NToggle {
    Layout.fillWidth: true
    label: "Random password icons"
    description: "Cute icons used to hide your password."
    checked: Settings.data.general.passwordChars
    onToggled: checked => Settings.data.general.passwordChars = checked
    defaultValue: Settings.getDefaultValue("general.passwordChars")
  }

  NToggle {
    Layout.fillWidth: true
    label: "Compact lock screen"
    description: "Smaller session buttons and status readout."
    checked: Settings.data.general.compactLockScreen
    onToggled: checked => Settings.data.general.compactLockScreen = checked
    defaultValue: Settings.getDefaultValue("general.compactLockScreen")
  }

  NToggle {
    Layout.fillWidth: true
    label: "Lockscreen animations"
    description: "Enable or disable lockscreen animations."
    checked: Settings.data.general.lockScreenAnimations
    onToggled: checked => Settings.data.general.lockScreenAnimations = checked
    defaultValue: Settings.getDefaultValue("general.lockScreenAnimations")
  }
}
