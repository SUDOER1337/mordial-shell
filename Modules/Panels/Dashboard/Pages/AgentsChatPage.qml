/*
* Agents Chat page for Mordial Shell
* Adapted from unified-ai-panel plugin
* Original author: SUDOER1337 (based on j-1in's work)
* Repository: https://github.com/noctalia-dev/noctalia-plugins
* Licensed under MIT License
*/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Widgets

Rectangle {
  id: root
  color: Color.mSurfaceVariant
  radius: Style.radiusL
  clip: true

  property ShellScreen screen

  property var mainInstance: null
  // When true the chat UI is swapped out for the inline settings view.
  property bool settingsMode: false

  // Reset to the chat view whenever the page is (re)shown.
  function onPageShown() {
    settingsMode = false;
  }

  Component.onCompleted: {
    // Initialize the Agents Chat main instance
    var component = Qt.createComponent("AgentsChat/AgentsChatMain.qml");
    if (component.status === Component.Ready) {
      mainInstance = component.createObject(root);
      if (mainInstance) {
        Logger.i("AgentsChatPage", "Agents Chat main instance created");
      }
    } else if (component.status === Component.Error) {
      Logger.e("AgentsChatPage", "Failed to load AgentsChatMain:", component.errorString());
    } else {
      component.statusChanged.connect(function () {
        if (component.status === Component.Ready) {
          mainInstance = component.createObject(root);
          if (mainInstance) {
            Logger.i("AgentsChatPage", "Agents Chat main instance created (async)");
          }
        } else if (component.status === Component.Error) {
          Logger.e("AgentsChatPage", "Failed to load AgentsChatMain:", component.errorString());
        }
      });
    }
  }

  // Fallback - shown when the chat controller fails to load. Settings stay
  // reachable from here: a broken controller must not lock the user out of the
  // UI that could fix it.
  Item {
    anchors.fill: parent
    visible: !mainInstance && !root.settingsMode

    ColumnLayout {
      anchors.centerIn: parent
      spacing: Style.marginM

      NIcon {
        Layout.alignment: Qt.AlignHCenter
        icon: "sparkles"
        color: Color.mOnSurfaceVariant
        pointSize: Style.fontSizeXXL * 2
        applyUiScale: false
      }

      NText {
        Layout.alignment: Qt.AlignHCenter
        text: "Agents Chat"
        color: Color.mOnSurfaceVariant
        pointSize: Style.fontSizeL
        font.weight: Font.Medium
      }

      NText {
        Layout.alignment: Qt.AlignHCenter
        text: "The chat controller could not be loaded. Provider settings are still available."
        color: Color.mOnSurfaceVariant
        pointSize: Style.fontSizeS
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        Layout.maximumWidth: parent ? parent.width * 0.8 : 300
      }

      NButton {
        Layout.alignment: Qt.AlignHCenter
        text: "Open Agents Chat Settings"
        onClicked: root.settingsMode = true
      }
    }
  }

  // Load the Agents Chat view, or its inline settings when requested
  Loader {
    id: agentsChatLoader
    anchors.fill: parent
    anchors.margins: Style.marginM
    // The settings view works without a controller (it just cannot list live
    // models), so it must load even when the chat view cannot.
    active: root.settingsMode || mainInstance !== null
    source: root.settingsMode ? "AgentsChat/AgentsChatSettingsView.qml" : "AgentsChat/AgentsChatView.qml"

    onLoaded: {
      // The chat view and the settings view both need the controller: the
      // settings UI reads model lists from its provider slots.
      if (item) {
        item.mainInstance = mainInstance;
      }
    }
  }

  Connections {
    target: agentsChatLoader.item
    ignoreUnknownSignals: true

    // Settings button on the chat view: swap the chat UI for the settings UI.
    function onRequestSettings() {
      root.settingsMode = true;
    }

    // Back on the settings view: swap back to the chat UI.
    function onRequestClose() {
      root.settingsMode = false;
    }
  }
}
