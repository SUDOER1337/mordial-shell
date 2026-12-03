// File: Modules/Panels/Dashboard/Pages/AgentsChat/ProviderSettingsSlot.qml
// =============================================================================
// Settings block for one Agents Chat provider: enable toggle, base URL, connection
// test, model picker, temperature and system prompt. Rendered by AgentsChatSettings
// for every entry in the provider registry, so adding a provider does not mean
// copy-pasting another settings section.
//
// The model list comes from the live ProviderSlot owned by AgentsChatMain. A
// disabled provider has no slot (that is the point of the toggle), so its model
// picker only shows the stored value until the provider is enabled.
//
// Functions:
//   saveSettings()   - Write this provider's section to Settings
//   flush()          - Immediate save, used when leaving the settings view
//   scheduleSave()   - Debounced autosave trigger
//   testConnection() - Probe the provider's model endpoint
//   startServer()    - Run the provider's auto-start command, if any
//
// Internals:
//   handleTestPayload() - Parse the connection test response
//   handleTestStderr()  - Map test stderr to a message
//   handleTestExit()    - Map a failed test exit code
// =============================================================================

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "ProviderLogic.js" as ProviderLogic
import qs.Commons
import qs.Services.UI
import qs.Widgets

ColumnLayout {
  id: root

  property string providerKey: ""
  property var mainInstance: null

  readonly property var meta: ProviderLogic.provider(providerKey) || ({})
  readonly property string label: meta.label || providerKey
  readonly property var autoStartCommand: meta.autoStart ? meta.autoStart.command : []
  readonly property bool canAutoStart: autoStartCommand.length > 0

  // === Local edit state (seeded from Settings, written back on a debounce) ===
  property bool editEnabled: Settings.data.agentsChat?.[providerKey]?.enabled === true
  property string editBaseUrl: Settings.data.agentsChat?.[providerKey]?.baseUrl || ProviderLogic.defaultBaseUrl(providerKey)
  property string editModel: Settings.data.agentsChat?.[providerKey]?.model || ""
  property real editTemperature: Settings.data.agentsChat?.[providerKey]?.temperature ?? 0.7
  property string editSystemPrompt: Settings.data.agentsChat?.[providerKey]?.systemPrompt || ProviderLogic.DEFAULT_SYSTEM_PROMPT

  // === Live slot (null while the provider is disabled) ===
  readonly property var slot: {
    var revision = root.mainInstance ? root.mainInstance.slotsRevision : 0;
    return root.mainInstance ? root.mainInstance.getSlot(root.providerKey) : null;
  }
  property var testModels: []
  readonly property var availableModels: root.slot ? (root.slot.availableModels || []) : root.testModels
  readonly property bool isLoadingModels: (root.slot && root.slot.isLoadingModels) || testProcess.running
  readonly property string modelLoadError: root.slot ? (root.slot.modelLoadError || "") : ""

  // === Connection test state ===
  property string testStatus: ""
  property bool testSuccess: false

  // Seeded bindings fire their changed handlers during construction; without
  // these flags opening (and closing) the settings would rewrite every provider
  // section with freshly seeded defaults.
  property bool _ready: false
  property bool _dirty: false

  spacing: Style.marginS

  Timer {
    id: saveTimer
    interval: 300
    repeat: false
    onTriggered: root.saveSettings()
  }

  Component.onCompleted: root._ready = true

  onEditEnabledChanged: {
    if (root._ready)
      root.scheduleSave();
  }
  onEditBaseUrlChanged: {
    if (root._ready)
      root.scheduleSave();
  }
  onEditModelChanged: {
    if (root._ready)
      root.scheduleSave();
  }
  onEditTemperatureChanged: {
    if (root._ready)
      root.scheduleSave();
  }
  onEditSystemPromptChanged: {
    if (root._ready)
      root.scheduleSave();
  }

  // -- Header --
  NToggle {
    Layout.fillWidth: true
    label: root.label
    description: "Enable this provider. Disabled providers are not loaded or polled."
    checked: root.editEnabled
    onToggled: function (checked) {
      root.editEnabled = checked;
    }
    defaultValue: ProviderLogic.provider(providerKey)?.enabledByDefault === true
  }

  ColumnLayout {
    Layout.fillWidth: true
    spacing: Style.marginS
    enabled: root.editEnabled
    opacity: root.editEnabled ? 1.0 : 0.55

    NTextInput {
      Layout.fillWidth: true
      label: root.label + " URL"
      description: root.meta.kind === "ollama" ? "Base URL of your Ollama server (/api/chat and /api/tags are appended automatically)" : "Base URL of your OpenAI-compatible endpoint (/v1/chat/completions is appended automatically)"
      text: root.editBaseUrl
      placeholderText: ProviderLogic.defaultBaseUrl(root.providerKey)
      onTextChanged: root.editBaseUrl = text
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.marginS

      NButton {
        text: "Test Connection"
        onClicked: root.testConnection()
      }

      NText {
        Layout.fillWidth: true
        text: root.testStatus
        visible: text !== ""
        color: root.testSuccess ? Color.mPrimary : Color.mError
        pointSize: Style.fontSizeXS
        wrapMode: Text.WordWrap
      }
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.marginS

      NButton {
        visible: root.canAutoStart
        text: "Start " + root.label
        onClicked: root.startServer()
      }

      NButton {
        text: "Refresh Models"
        enabled: !root.isLoadingModels
        onClicked: {
          if (root.mainInstance && root.slot) {
            root.mainInstance.refreshProviderModels(root.providerKey);
          } else {
            root.testConnection();
          }
        }
      }

      NText {
        Layout.fillWidth: true
        text: root.isLoadingModels ? "Loading models..." : ""
        visible: text !== ""
        color: Color.mOnSurfaceVariant
        pointSize: Style.fontSizeXS
      }
    }

    NComboBox {
      Layout.fillWidth: true
      visible: root.availableModels.length > 0
      label: root.label + " Model"
      description: root.editEnabled ? "Select the model to use for this provider" : "Enable this provider to load its model list"
      model: {
        var items = [];
        for (var i = 0; i < root.availableModels.length; i++) {
          items.push({
                       "key": root.availableModels[i],
                       "name": root.availableModels[i]
                     });
        }
        // Keep the stored model selectable before the list has been fetched.
        if (root.editModel !== "" && root.availableModels.indexOf(root.editModel) === -1) {
          items.unshift({
                          "key": root.editModel,
                          "name": root.editModel
                        });
        }
        return items;
      }
      currentKey: root.editModel
      onSelected: function (key) {
        root.editModel = key;
      }
      enabled: !root.isLoadingModels && root.availableModels.length > 0
    }

    NTextInput {
      Layout.fillWidth: true
      visible: root.availableModels.length === 0
      label: root.label + " Model ID"
      description: "Enter the model identifier returned by your provider. Use Refresh Models to load choices."
      text: root.editModel
      onTextChanged: root.editModel = text
    }

    NText {
      Layout.fillWidth: true
      visible: text !== ""
      text: {
        if (root.modelLoadError !== "") {
          return root.modelLoadError;
        }
        if (!root.editEnabled || root.isLoadingModels || root.availableModels.length > 0) {
          return "";
        }
        return "No models loaded yet. Use Refresh Models.";
      }
      color: root.modelLoadError !== "" ? Color.mError : Color.mOnSurfaceVariant
      pointSize: Style.fontSizeXS
      wrapMode: Text.WordWrap
    }

    ColumnLayout {
      Layout.fillWidth: true
      spacing: Style.marginS

      NLabel {
        label: root.label + " Temperature: " + root.editTemperature.toFixed(1)
        description: "Controls randomness in responses"
      }

      NSlider {
        Layout.fillWidth: true
        from: 0
        to: 2
        stepSize: 0.1
        value: root.editTemperature
        onValueChanged: root.editTemperature = value
      }
    }

    ColumnLayout {
      Layout.fillWidth: true
      spacing: Style.marginS

      NLabel {
        label: root.label + " System Prompt"
        description: "Instructions prepended to every conversation"
      }

      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 80
        color: Color.mSurface
        radius: Style.radiusS
        border.color: Color.mOutline
        border.width: 1

        ScrollView {
          anchors.fill: parent
          anchors.margins: Style.marginS

          TextArea {
            text: root.editSystemPrompt
            placeholderText: "Enter system prompt..."
            color: Color.mOnSurface
            font.pointSize: Style.fontSizeS
            wrapMode: TextArea.Wrap
            background: null
            onTextChanged: root.editSystemPrompt = text
          }
        }
      }
    }
  }

  NDivider {
    Layout.fillWidth: true
    Layout.topMargin: Style.marginM
    Layout.bottomMargin: Style.marginM
  }

  /** Debounce an autosave. */
  function scheduleSave() {
    root._dirty = true;
    saveTimer.restart();
  }

  /** Persist this provider's settings section (only when it was edited). */
  function saveSettings() {
    if (!root._dirty || !Settings.data.agentsChat) {
      return;
    }
    root._dirty = false;

    if (!Settings.data.agentsChat[root.providerKey]) {
      Settings.data.agentsChat[root.providerKey] = {};
    }

    var section = Settings.data.agentsChat[root.providerKey];
    section.enabled = root.editEnabled;
    section.baseUrl = root.editBaseUrl;
    section.model = root.editModel;
    section.temperature = root.editTemperature;
    section.systemPrompt = root.editSystemPrompt;
    Settings.saveImmediate();
  }

  /** Flush pending edits when the settings view is closed. */
  function flush() {
    saveTimer.stop();
    root.saveSettings();
  }

  /** Probe the provider's model endpoint. */
  function testConnection() {
    if (testProcess.running)
      return;
    root.testModels = [];
    root.testStatus = "Testing " + root.label + " connection...";
    root.testSuccess = false;

    var endpoint = ProviderLogic.resolveModelsEndpoint(root.providerKey, root.editBaseUrl);
    testProcess.command = ["curl", "-s", "-S", "--connect-timeout", "5", "--max-time", "10", "-f", endpoint];
    testProcess.running = true;
  }

  /** Start the provider's server when the registry declares a command. */
  function startServer() {
    if (!root.canAutoStart) {
      return;
    }
    Quickshell.execDetached(root.autoStartCommand);
    ToastService.showNotice(root.label + " start command sent");
  }

  /** Parse the connection test response. @param text - Raw stdout */
  function handleTestPayload(text) {
    if (!text || text.trim() === "") {
      root.testStatus = "No response from server.";
      root.testSuccess = false;
      return;
    }

    var result = ProviderLogic.parseModels(root.providerKey, text);
    if (result.error) {
      root.testStatus = "Connected but response format unexpected.";
      root.testSuccess = false;
      return;
    }

    root.testModels = result.models.map(function (entry) {
      return entry.name;
    });
    root.testStatus = "Connected. Found " + result.models.length + " model(s).";
    root.testSuccess = true;
  }

  /** Map test stderr to a message. @param text - Raw stderr */
  function handleTestStderr(text) {
    if (!text || text.trim() === "") {
      return;
    }
    root.testStatus = ProviderLogic.describeConnectionError(root.providerKey, text, root.editBaseUrl);
    root.testSuccess = false;
  }

  /** Map a failed test exit code. @param exitCode - curl exit code */
  function handleTestExit(exitCode) {
    if (exitCode === 0 || root.testSuccess || root.testStatus.indexOf("Testing") !== 0) {
      return;
    }
    root.testStatus = ProviderLogic.describeExitCode(root.providerKey, exitCode);
    root.testSuccess = false;
  }

  Process {
    id: testProcess

    stdout: StdioCollector {
      onStreamFinished: root.handleTestPayload(text)
    }

    stderr: StdioCollector {
      onStreamFinished: root.handleTestStderr(text)
    }

    onExited: function (exitCode, exitStatus) {
      root.handleTestExit(exitCode);
    }
  }
}
