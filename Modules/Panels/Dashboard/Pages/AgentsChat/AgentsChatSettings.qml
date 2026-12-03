/*
* Agents Chat settings content, shown inline on the Dashboard.
* Provider sections are generated from the provider registry
* (ProviderSettingsSlot.qml), so adding or removing a provider does not touch
* this file's layout.
* Adapted from unified-ai-panel plugin
* Original author: SUDOER1337 (based on j-1in's work)
* Repository: https://github.com/noctalia-dev/noctalia-plugins
* Licensed under MIT License
*/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "ProviderLogic.js" as ProviderLogic
import qs.Commons
import qs.Modules.Panels.Dashboard.Pages.AgentsChat
import qs.Widgets

ColumnLayout {
  id: root

  // Live chat controller, used for model lists and manual refreshes.
  property var mainInstance: null

  // Active provider selection
  property string editActiveProvider: Settings.data.agentsChat?.activeProvider || ProviderLogic.DEFAULT_PROVIDER

  // General Settings
  property int editMaxHistoryLength: Settings.data.agentsChat?.maxHistoryLength || 100

  // Internet Search Settings
  property bool editInternetSearchEnabled: Settings.data.agentsChat?.internetSearch?.enabled || false
  property string editInternetSearchProvider: Settings.data.agentsChat?.internetSearch?.provider || "duckduckgo"
  property int editInternetSearchMaxResults: Settings.data.agentsChat?.internetSearch?.maxResults || 5
  property string editInternetSearchSearxngUrl: Settings.data.agentsChat?.internetSearch?.searxngUrl || ""
  property bool editInternetSearchSearxngJsonMode: Settings.data.agentsChat?.internetSearch?.searxngJsonMode !== false
  property bool editInternetSearchFollowUpRephrase: Settings.data.agentsChat?.internetSearch?.followUpRephrase || false

  readonly property var enabledProviderKeys: ProviderLogic.PROVIDER_ORDER.filter(function (key) {
    return Settings.data.agentsChat?.[key]?.enabled !== false;
  })

  // Never show a disabled provider as selected: fall back to the first one
  // that is actually enabled.
  readonly property string effectiveActiveProvider: {
    if (enabledProviderKeys.indexOf(editActiveProvider) !== -1) {
      return editActiveProvider;
    }
    return enabledProviderKeys.length > 0 ? enabledProviderKeys[0] : "";
  }

  spacing: Style.marginM

  // Seeded bindings fire their changed handlers during construction; the guard
  // keeps merely opening the settings view from rewriting the settings file.
  property bool _ready: false

  Component.onCompleted: {
    root._ready = true;
    Logger.i("AgentsChatSettings", "Settings UI loaded");
  }

  // -- Auto-persist --
  // Every edit is written back to Settings after a short debounce, so there is
  // no Save button and a partly-typed value is never lost when leaving.
  Timer {
    id: saveTimer
    interval: 300
    repeat: false
    onTriggered: root.saveSettings()
  }

  function scheduleSave() {
    if (root._ready)
      saveTimer.restart();
  }

  onEditActiveProviderChanged: root.scheduleSave()
  onEditMaxHistoryLengthChanged: root.scheduleSave()
  onEditInternetSearchEnabledChanged: root.scheduleSave()
  onEditInternetSearchProviderChanged: root.scheduleSave()
  onEditInternetSearchMaxResultsChanged: root.scheduleSave()
  onEditInternetSearchSearxngUrlChanged: root.scheduleSave()
  onEditInternetSearchSearxngJsonModeChanged: root.scheduleSave()
  onEditInternetSearchFollowUpRephraseChanged: root.scheduleSave()

  // ==================
  // Active Provider
  // ==================
  NText {
    text: "Active Provider"
    pointSize: Style.fontSizeM
    font.weight: Font.Bold
    color: Color.mOnSurface
  }

  NComboBox {
    Layout.fillWidth: true
    label: "Active Provider"
    description: "Select which enabled provider is used for chat"
    model: root.enabledProviderKeys.map(function (key) {
      return {
        "key": key,
        "name": ProviderLogic.providerLabel(key)
      };
    })
    currentKey: root.effectiveActiveProvider
    onSelected: function (key) {
      root.editActiveProvider = key;
      if (Settings.data.agentsChat) {
        Settings.data.agentsChat.activeProvider = key;
        Settings.saveImmediate();
      }
    }
    defaultValue: ProviderLogic.DEFAULT_PROVIDER
    enabled: root.enabledProviderKeys.length > 0
  }

  NText {
    Layout.fillWidth: true
    visible: root.enabledProviderKeys.length === 0
    text: "No provider is enabled. Enable at least one below to use Agents Chat."
    color: Color.mError
    pointSize: Style.fontSizeXS
    wrapMode: Text.WordWrap
  }

  NDivider {
    Layout.fillWidth: true
    Layout.topMargin: Style.marginM
    Layout.bottomMargin: Style.marginM
  }

  // ==================
  // Provider Slots
  // ==================
  NText {
    text: "Providers"
    pointSize: Style.fontSizeM
    font.weight: Font.Bold
    color: Color.mOnSurface
  }

  Repeater {
    id: providerRepeater
    model: ProviderLogic.PROVIDER_ORDER

    delegate: ProviderSettingsSlot {
      Layout.fillWidth: true
      providerKey: modelData
      mainInstance: root.mainInstance
    }
  }

  // ==================
  // Internet Search Settings
  // ==================
  NText {
    text: "Internet Search"
    pointSize: Style.fontSizeM
    font.weight: Font.Bold
    color: Color.mOnSurface
  }

  NToggle {
    Layout.fillWidth: true
    label: "Enable Internet Search"
    description: "When enabled, every message gets web search results injected as context before the LLM responds"
    checked: root.editInternetSearchEnabled
    onToggled: function (checked) {
      root.editInternetSearchEnabled = checked;
    }
    defaultValue: false
  }

  NComboBox {
    Layout.fillWidth: true
    enabled: root.editInternetSearchEnabled
    label: "Search Provider"
    description: "Which search engine to use for web lookups"
    model: [
      {
        "key": "duckduckgo",
        "name": "DuckDuckGo (scrape)"
      },
      {
        "key": "searxng",
        "name": "SearXNG (self-hosted)"
      },
      {
        "key": "startpage",
        "name": "StartPage (scrape)"
      }
    ]
    currentKey: root.editInternetSearchProvider
    onSelected: function (key) {
      root.editInternetSearchProvider = key;
    }
    defaultValue: "duckduckgo"
  }

  NTextInput {
    Layout.fillWidth: true
    visible: root.editInternetSearchProvider === "searxng"
    enabled: root.editInternetSearchEnabled
    label: "SearXNG Instance URL"
    description: "URL of your self-hosted SearXNG instance (e.g. https://searxng.example.com)"
    text: root.editInternetSearchSearxngUrl
    placeholderText: "https://searxng.example.com"
    onTextChanged: root.editInternetSearchSearxngUrl = text
  }

  NToggle {
    Layout.fillWidth: true
    visible: root.editInternetSearchProvider === "searxng"
    enabled: root.editInternetSearchEnabled
    label: "SearXNG JSON Mode"
    description: "Use JSON API for cleaner results (recommended). Disable if you have HTML-only mode."
    checked: root.editInternetSearchSearxngJsonMode
    onToggled: function (checked) {
      root.editInternetSearchSearxngJsonMode = checked;
    }
    defaultValue: true
  }

  ColumnLayout {
    Layout.fillWidth: true
    enabled: root.editInternetSearchEnabled
    spacing: Style.marginS

    NLabel {
      label: "Max Results: " + root.editInternetSearchMaxResults
      description: "Number of search results to include as context (1-10)"
    }

    NSlider {
      Layout.fillWidth: true
      from: 1
      to: 10
      stepSize: 1
      value: root.editInternetSearchMaxResults
      onValueChanged: root.editInternetSearchMaxResults = value
    }
  }

  NToggle {
    Layout.fillWidth: true
    enabled: root.editInternetSearchEnabled
    label: "Rephrase Follow-up Questions"
    description: "For multi-turn conversations, rephrase follow-up questions into standalone search queries via a quick LLM call"
    checked: root.editInternetSearchFollowUpRephrase
    onToggled: function (checked) {
      root.editInternetSearchFollowUpRephrase = checked;
    }
    defaultValue: true
  }

  NDivider {
    Layout.fillWidth: true
    Layout.topMargin: Style.marginM
    Layout.bottomMargin: Style.marginM
  }

  // ==================
  // General Settings
  // ==================
  NText {
    text: "General Settings"
    pointSize: Style.fontSizeM
    font.weight: Font.Bold
    color: Color.mOnSurface
  }

  // Max history length
  ColumnLayout {
    Layout.fillWidth: true
    spacing: Style.marginS

    NLabel {
      label: "Max History Length: " + root.editMaxHistoryLength
      description: "Maximum number of messages to keep in chat history (10-500)"
    }

    NSlider {
      Layout.fillWidth: true
      from: 10
      to: 500
      stepSize: 10
      value: root.editMaxHistoryLength
      onValueChanged: root.editMaxHistoryLength = value
    }
  }

  // ==================
  // Save Function
  // ==================
  /** Flush provider slots and persist the shell-level settings. */
  function saveSettings() {
    if (!Settings.data.agentsChat) {
      return;
    }

    // Provider sections own their fields; flush any pending debounce first.
    for (var i = 0; i < providerRepeater.count; i++) {
      var providerSlot = providerRepeater.itemAt(i);
      if (providerSlot && providerSlot.flush) {
        providerSlot.flush();
      }
    }

    if (root.effectiveActiveProvider !== "") {
      Settings.data.agentsChat.activeProvider = root.effectiveActiveProvider;
    }

    Settings.data.agentsChat.maxHistoryLength = root.editMaxHistoryLength;

    Settings.data.agentsChat.internetSearch.enabled = root.editInternetSearchEnabled;
    Settings.data.agentsChat.internetSearch.provider = root.editInternetSearchProvider;
    Settings.data.agentsChat.internetSearch.maxResults = root.editInternetSearchMaxResults;
    Settings.data.agentsChat.internetSearch.searxngUrl = root.editInternetSearchSearxngUrl;
    Settings.data.agentsChat.internetSearch.searxngJsonMode = root.editInternetSearchSearxngJsonMode;
    Settings.data.agentsChat.internetSearch.followUpRephrase = root.editInternetSearchFollowUpRephrase;

    Settings.saveImmediate();
    Logger.i("AgentsChatSettings", "Settings saved successfully");
  }
}
