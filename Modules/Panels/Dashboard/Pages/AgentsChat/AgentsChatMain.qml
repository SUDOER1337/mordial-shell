// File: Modules/Panels/Dashboard/Pages/AgentsChat/AgentsChatMain.qml
// =============================================================================
// Agents Chat controller. Owns conversation state, the state cache, web search and
// provider orchestration. Every *enabled* provider gets a lazily created
// ProviderSlot (see ProviderSlot.qml); disabled providers are never
// instantiated, so nothing polls their server.
//
// Functions:
//   sendMessage(text)              - Send a user message (with optional web search)
//   editMessage(id, content)       - Truncate history and regenerate from an edit
//   regenerateLastResponse()       - Re-run the last assistant turn
//   stopGeneration()               - Abort streaming and keep the partial reply
//   clearMessages()                - Reset the conversation
//   changeModel(model)             - Persist the active provider's model
//   buildConversationHistory()     - Messages in API turn format
//
// Provider orchestration:
//   getSlot(key)                   - Live slot for an enabled provider
//   registerSlot() / unregisterSlot() - Keep the slot map in sync
//   refreshActiveModels()          - Manual refresh of the active provider
//   refreshProviderModels(key)     - Manual refresh from the settings UI
//   ensureActiveProvider()         - Persist a fallback when the active one is off
//
// State cache:
//   ensureCacheDir()               - Create the cache directory
//   loadStateFromCache()           - Restore conversation from disk
//   saveState() / performSaveState() - Debounced persistence
//
// Web search:
//   startRephrase(text)            - Turn a follow-up into a standalone query
//   startWebSearch(query)          - Run the configured search engine
//
// Internals:
//   providerSection(key)           - Settings section for a provider
//   providerBaseUrl/Model/Temperature/SystemPrompt(key) - Slot config bindings
//   handleSlotChunk/Finished/Failed() - Slot signal routing
//   abortAllSlots()                - Cancel every live slot
//   finishInterruptedStream()      - Keep partial output when a slot disappears
//   cleanupProcesses()             - Shutdown hook
// =============================================================================

import QtQml

import QtQuick
import Quickshell
import Quickshell.Io
import "ProviderLogic.js" as ProviderLogic
import qs.Commons
import qs.Modules.Panels.Dashboard.Pages.AgentsChat
import qs.Services.UI

Item {
  id: root

  // === Chat state ===
  property var messages: []
  property bool isGenerating: false
  property string currentResponse: ""
  property string errorMessage: ""
  property bool isManuallyStopped: false
  property string streamingProvider: ""

  // === Provider selection ===
  // The stored provider is what the user picked; the effective provider skips
  // disabled entries without rewriting the user's choice on every reload.
  readonly property string storedProvider: Settings.data.agentsChat?.activeProvider || ProviderLogic.DEFAULT_PROVIDER
  readonly property var enabledProviderKeys: ProviderLogic.PROVIDER_ORDER.filter(function (key) {
    return Settings.data.agentsChat?.[key]?.enabled !== false;
  })
  readonly property string activeProvider: {
    if (enabledProviderKeys.indexOf(storedProvider) !== -1) {
      return storedProvider;
    }
    return enabledProviderKeys.length > 0 ? enabledProviderKeys[0] : "";
  }
  readonly property bool hasEnabledProvider: enabledProviderKeys.length > 0

  // Slots are created by the Instantiator below. `slotsRevision` invalidates
  // bindings that read `slotMap` (function calls are not tracked on their own).
  property var slotMap: ({})
  property int slotsRevision: 0
  readonly property var activeSlot: {
    var _revision = slotsRevision;
    return slotMap[activeProvider] || null;
  }

  // === Active provider data (read by AgentsChatView) ===
  readonly property var availableModels: activeSlot ? (activeSlot.availableModels || []) : []
  readonly property string model: activeSlot ? activeSlot.model : ""
  readonly property bool isLoadingModels: activeSlot ? activeSlot.isLoadingModels : false
  readonly property string modelLoadError: activeSlot ? activeSlot.modelLoadError : ""
  readonly property string providerLabel: ProviderLogic.providerLabel(activeProvider)
  readonly property string providerBadgeColor: ProviderLogic.providerBadgeColor(activeProvider)

  // === Cache directory for state ===
  // Keep the legacy directory name: changing it would orphan existing chats.
  readonly property string cacheDir: typeof Settings !== 'undefined' && Settings.cacheDir ? Settings.cacheDir + "agnoctural-ai-chat/" : ""
  readonly property string stateCachePath: cacheDir + "state.json"

  property string activeTab: "ai"
  property string chatInputText: ""
  property int chatInputCursorPosition: 0

  // === Internet Search state ===
  property bool isSearchingWeb: false
  property bool isRephrasing: false
  property string pendingSearchQuery: ""

  // === Internet Search settings ===
  readonly property bool internetSearchEnabled: Settings.data.agentsChat?.internetSearch?.enabled || false
  readonly property string internetSearchProvider: Settings.data.agentsChat?.internetSearch?.provider || "duckduckgo"
  readonly property int internetSearchMaxResults: Settings.data.agentsChat?.internetSearch?.maxResults || 5
  readonly property string internetSearchSearxngUrl: Settings.data.agentsChat?.internetSearch?.searxngUrl || ""
  readonly property bool internetSearchSearxngJsonMode: Settings.data.agentsChat?.internetSearch?.searxngJsonMode !== false
  readonly property bool internetSearchFollowUpRephrase: Settings.data.agentsChat?.internetSearch?.followUpRephrase || false

  Component.onCompleted: {
    Logger.i("AgentsChat", "Agents Chat main instance initialized");
    ensureCacheDir();
    var slot = root.activeSlot;
    if (slot) {
      slot.ensureModels();
    }
  }

  Component.onDestruction: {
    root.cleanupProcesses();
  }

  onEnabledProviderKeysChanged: {
    if (root.isGenerating) {
      root.stopGeneration();
    }
    root.ensureActiveProvider();
  }

  onActiveProviderChanged: {
    if (root.isGenerating) {
      root.stopGeneration();
    }
    var slot = root.activeSlot;
    if (slot) {
      slot.ensureModels();
    }
  }

  // =====================
  // Provider Slots
  // =====================

  // One slot per enabled provider. Disabling a provider destroys its slot,
  // which aborts any in-flight request and stops all its timers.
  Instantiator {
    id: providerSlots
    model: root.enabledProviderKeys

    delegate: ProviderSlot {
      required property var modelData

      providerKey: modelData
      isActive: modelData === root.activeProvider
      baseUrl: root.providerBaseUrl(modelData)
      model: root.providerModel(modelData)
      temperature: root.providerTemperature(modelData)
      systemPrompt: root.providerSystemPrompt(modelData)

      onChunk: function (text) {
        root.handleSlotChunk(providerKey, text);
      }
      onFinished: function (fullText) {
        root.handleSlotFinished(providerKey, fullText);
      }
      onFailed: function (message) {
        root.handleSlotFailed(providerKey, message);
      }
    }

    onObjectAdded: function (index, object) {
      root.registerSlot(object);
    }

    onObjectRemoved: function (index, object) {
      root.unregisterSlot(object);
    }
  }

  /** Register a newly created slot. */
  function registerSlot(slot) {
    if (!slot || !slot.providerKey) {
      return;
    }
    root.slotMap[slot.providerKey] = slot;
    root.slotsRevision += 1;
  }

  /** Drop a destroyed slot, keeping a partial reply if the stream was cut. */
  function unregisterSlot(slot) {
    if (!slot) {
      return;
    }
    // The delegate may already be torn down, so resolve its key by identity
    // instead of trusting the object's own properties.
    var key = "";
    for (var candidate in root.slotMap) {
      if (root.slotMap[candidate] === slot) {
        key = candidate;
        break;
      }
    }
    if (key === "") {
      return;
    }
    if (root.isGenerating && root.streamingProvider === key) {
      root.finishInterruptedStream();
    }
    delete root.slotMap[key];
    root.slotsRevision += 1;
  }

  /** Live slot for an enabled provider, or null when it is disabled. */
  function getSlot(key) {
    return root.slotMap[key] || null;
  }

  /** Refresh the active provider's model list. */
  function refreshActiveModels() {
    var slot = root.activeSlot;
    if (slot) {
      slot.refreshModels();
    }
  }

  /** Refresh one provider's model list (used by the settings UI). */
  function refreshProviderModels(key) {
    var slot = root.getSlot(key);
    if (slot) {
      slot.refreshModels();
    }
  }

  /** Persist the first enabled provider when the stored one is disabled. */
  function ensureActiveProvider() {
    if (root.enabledProviderKeys.length === 0) {
      return;
    }
    if (root.enabledProviderKeys.indexOf(root.storedProvider) !== -1) {
      return;
    }
    Settings.data.agentsChat.activeProvider = root.enabledProviderKeys[0];
    Settings.saveImmediate();
    Logger.i("AgentsChat", "Active provider fell back to: " + root.enabledProviderKeys[0]);
  }

  // === Provider config readers (also used by slot bindings) ===

  /** Settings section for a provider, or null when the key is unknown. */
  function providerSection(key) {
    return Settings.data.agentsChat ? Settings.data.agentsChat[key] : null;
  }

  /** Configured base URL with a registry fallback. */
  function providerBaseUrl(key) {
    var section = root.providerSection(key);
    var value = section && section.baseUrl ? section.baseUrl.trim() : "";
    return value !== "" ? value : ProviderLogic.defaultBaseUrl(key);
  }

  /** Configured model id. */
  function providerModel(key) {
    var section = root.providerSection(key);
    return section && section.model ? section.model : "";
  }

  /** Configured temperature. */
  function providerTemperature(key) {
    var section = root.providerSection(key);
    return section && typeof section.temperature === "number" ? section.temperature : 0.7;
  }

  /** Configured system prompt with the default fallback. */
  function providerSystemPrompt(key) {
    var section = root.providerSection(key);
    var value = section && section.systemPrompt ? section.systemPrompt.trim() : "";
    return value !== "" ? value : ProviderLogic.DEFAULT_SYSTEM_PROMPT;
  }

  // =====================
  // Chat state helpers
  // =====================

  /** Change the active provider's model from the chat header. */
  function changeModel(newModel) {
    var key = root.activeProvider;
    var section = root.providerSection(key);
    if (!section) {
      return;
    }
    section.model = newModel;
    Settings.saveImmediate();
    Logger.i("AgentsChat", "Model changed to: " + newModel);
  }

  /** Ensure the state cache directory exists. */
  function ensureCacheDir() {
    if (cacheDir) {
      Quickshell.execDetached(["mkdir", "-p", cacheDir]);
    }
  }

  // FileView for state cache
  FileView {
    id: stateCacheFile
    path: root.stateCachePath
    watchChanges: false

    onLoaded: loadStateFromCache()
    onLoadFailed: function (error) {
      if (error === 2)
        Logger.d("AgentsChat", "No cache file found, starting fresh");
      else
        Logger.e("AgentsChat", "Failed to load state cache: " + error);
    }
  }

  /** Restore conversation state from the cache file. */
  function loadStateFromCache() {
    var content = stateCacheFile.text();
    var result = ProviderLogic.processLoadedState(content);

    if (!result) {
      Logger.d("AgentsChat", "Empty cache file, starting fresh");
      return;
    }

    if (result.error) {
      Logger.e("AgentsChat", "Failed to parse state cache: " + result.error);
      return;
    }

    root.messages = result.messages;
    root.activeTab = result.activeTab;
    root.chatInputText = result.chatInputText;
    root.chatInputCursorPosition = result.chatInputCursorPosition;
    Logger.d("AgentsChat", "Loaded " + root.messages.length + " messages from cache");
  }

  // Debounced save timer
  Timer {
    id: saveStateTimer
    interval: 500
    onTriggered: performSaveState()
  }

  property bool saveStateQueued: false

  /** Queue a debounced state save. */
  function saveState() {
    saveStateQueued = true;
    saveStateTimer.restart();
  }

  /** Write conversation state to disk. */
  function performSaveState() {
    if (!saveStateQueued || !cacheDir)
      return;
    saveStateQueued = false;

    try {
      ensureCacheDir();
      var maxHistory = Settings.data.agentsChat?.maxHistoryLength || 100;
      var dataStr = ProviderLogic.prepareStateForSave(root.messages, root.activeTab, maxHistory, root.chatInputText, root.chatInputCursorPosition);
      stateCacheFile.setText(dataStr);
    } catch (e) {
      Logger.e("AgentsChat", "Failed to save state cache: " + e);
    }
  }

  /** Append a message to the conversation. */
  function addMessage(role, content) {
    var newMessage = {
      "id": Date.now().toString(),
      "role": role,
      "content": content,
      "timestamp": new Date().toISOString()
    };
    root.messages = [...root.messages, newMessage];
    saveState();
    return newMessage;
  }

  /** Reset the conversation. */
  function clearMessages() {
    root.messages = [];
    saveState();
    Logger.i("AgentsChat", "Chat history cleared");
  }

  // =====================
  // Chat Functions
  // =====================

  /** Send a user message to the active provider, optionally with web search. */
  function sendMessage(userMessage) {
    Logger.i("AgentsChat", "sendMessage called with: " + userMessage);
    if (!userMessage || userMessage.trim() === "")
      return;
    if (root.isGenerating)
      return;

    if (!root.hasEnabledProvider) {
      root.errorMessage = "No Agents Chat provider enabled. Open settings to enable one.";
      ToastService.showError(root.errorMessage);
      return;
    }

    var slot = root.activeSlot;
    if (!slot || !slot.model || slot.model.trim() === "") {
      root.errorMessage = "Please select a model in settings";
      ToastService.showError(root.errorMessage);
      return;
    }

    addMessage("user", userMessage.trim());
    root.isGenerating = true;
    root.isManuallyStopped = false;
    root.currentResponse = "";
    root.errorMessage = "";
    root.isRephrasing = false;
    root.isSearchingWeb = false;

    if (root.internetSearchEnabled) {
      var isFollowUp = root.messages.length > 1;
      if (isFollowUp && root.internetSearchFollowUpRephrase) {
        startRephrase(userMessage.trim());
      } else {
        startWebSearch(userMessage.trim());
      }
    } else {
      root.sendWithActiveSlot("");
    }
  }

  /** Send the built conversation history through the active slot.
  *  @param promptOverride - Search-enhanced system prompt, or ""
  */
  function sendWithActiveSlot(promptOverride) {
    var slot = root.activeSlot;
    if (!slot) {
      root.isGenerating = false;
      root.errorMessage = "No Agents Chat provider enabled. Open settings to enable one.";
      return;
    }
    root.streamingProvider = slot.providerKey;
    slot.send(root.buildConversationHistory(), promptOverride);
  }

  /** Route a streamed chunk into the visible response. */
  function handleSlotChunk(key, text) {
    if (!root.isGenerating || key !== root.streamingProvider) {
      return;
    }
    root.currentResponse += text;
  }

  /** Finalize a completed stream. */
  function handleSlotFinished(key, fullText) {
    if (!root.isGenerating || key !== root.streamingProvider) {
      return;
    }
    root.isGenerating = false;
    root.streamingProvider = "";
    root.currentResponse = "";

    if (fullText && fullText.trim() !== "") {
      root.addMessage("assistant", fullText.trim());
    }
    root.chatInputText = "";
    root.chatInputCursorPosition = 0;
    root.saveState();
  }

  /** Surface a slot failure. */
  function handleSlotFailed(key, message) {
    if (!root.isGenerating || key !== root.streamingProvider) {
      return;
    }
    root.isGenerating = false;
    root.streamingProvider = "";
    root.currentResponse = "";
    root.errorMessage = message || "Request failed";
  }

  /** Keep whatever was streamed before a slot disappeared (provider disabled). */
  function finishInterruptedStream() {
    root.isGenerating = false;
    root.streamingProvider = "";
    if (root.currentResponse.trim() !== "") {
      root.addMessage("assistant", root.currentResponse.trim());
    }
    root.currentResponse = "";
    root.saveState();
  }

  /** Edit a message and regenerate from there. */
  function editMessage(id, newContent) {
    if (root.isGenerating)
      return;
    if (!newContent || newContent.trim() === "")
      return;

    var index = -1;
    for (var i = 0; i < root.messages.length; i++) {
      if (root.messages[i].id === id) {
        index = i;
        break;
      }
    }
    if (index === -1)
      return;

    root.messages = root.messages.slice(0, index);
    sendMessage(newContent);
  }

  /** Regenerate the last assistant response. */
  function regenerateLastResponse() {
    if (root.isGenerating)
      return;
    if (root.messages.length < 2)
      return;

    var lastIndex = -1;
    for (var i = root.messages.length - 1; i >= 0; i--) {
      if (root.messages[i].role === "assistant") {
        lastIndex = i;
        break;
      }
    }

    if (lastIndex >= 0) {
      root.messages = root.messages.slice(0, lastIndex);
      saveState();
      root.isGenerating = true;
      root.currentResponse = "";
      root.errorMessage = "";
      root.sendWithActiveSlot("");
    }
  }

  /** Stop generation, keeping the partial reply. */
  function stopGeneration() {
    if (!root.isGenerating)
      return;
    Logger.i("AgentsChat", "Stopping generation");

    root.isManuallyStopped = true;
    if (rephraseProcess.running)
      rephraseProcess.running = false;
    if (webSearchProcess.running)
      webSearchProcess.running = false;

    root.abortAllSlots();

    root.isGenerating = false;
    root.isRephrasing = false;
    root.isSearchingWeb = false;
    if (root.currentResponse.trim() !== "") {
      root.addMessage("assistant", root.currentResponse.trim());
    }
    root.currentResponse = "";
    root.streamingProvider = "";
  }

  /** Abort every live provider slot. */
  function abortAllSlots() {
    for (var key in root.slotMap) {
      if (root.slotMap[key] && root.slotMap[key].abort) {
        root.slotMap[key].abort();
      }
    }
  }

  /** Build conversation history in API turn format. */
  function buildConversationHistory() {
    var history = [];
    for (var i = 0; i < root.messages.length; i++) {
      history.push({
                     "role": root.messages[i].role,
                     "content": root.messages[i].content
                   });
    }
    return history;
  }

  /** Shutdown hook: cancel slots and the web search/rephrase helpers. */
  function cleanupProcesses() {
    root.abortAllSlots();
    if (rephraseProcess.running)
      rephraseProcess.running = false;
    if (webSearchProcess.running)
      webSearchProcess.running = false;
  }

  // =====================
  // Web Search: Rephrase follow-up question
  // =====================

  /** Rephrase a follow-up question into a standalone search query. */
  function startRephrase(userMessage) {
    Logger.i("AgentsChat", "Rephrasing follow-up question");
    root.isRephrasing = true;
    root.errorMessage = "";

    var slot = root.activeSlot;
    if (!slot) {
      root.isRephrasing = false;
      root.isGenerating = false;
      root.errorMessage = "No Agents Chat provider enabled. Open settings to enable one.";
      return;
    }

    var history = [];
    for (var i = 0; i < root.messages.length - 1; i++) {
      history.push({
                     "role": root.messages[i].role,
                     "content": root.messages[i].content
                   });
    }

    var commandData = ProviderLogic.buildRephraseCommand(slot.providerKey, slot.baseUrl, slot.model, history, userMessage);
    Logger.i("AgentsChat", "Rephrase: endpoint=" + commandData.url);

    rephraseProcess.command = commandData.args;
    rephraseProcess.running = true;
  }

  Process {
    id: rephraseProcess
    property string result: ""

    stdout: StdioCollector {
      onStreamFinished: {
        rephraseProcess.result = ProviderLogic.parseRephraseResult(text || "");
      }
    }

    stderr: StdioCollector {
      onStreamFinished: {
        if (text && text.trim() !== "") {
          Logger.e("AgentsChat", "Rephrase stderr: " + text);
        }
      }
    }

    onExited: function (exitCode, exitStatus) {
      if (root.isManuallyStopped) {
        root.isManuallyStopped = false;
        return;
      }
      root.isRephrasing = false;

      var query = rephraseProcess.result;
      if (query === "" || exitCode !== 0) {
        Logger.w("AgentsChat", "Rephrase failed, falling back to original message");
        query = root.messages[root.messages.length - 1].content;
      } else {
        Logger.i("AgentsChat", "Rephrased query: " + query);
      }
      root.startWebSearch(query);
    }
  }

  // =====================
  // Web Search: Search engine query
  // =====================

  /** Run the configured search engine and inject the results. */
  function startWebSearch(query) {
    Logger.i("AgentsChat", "Web searching for: " + query);
    root.isSearchingWeb = true;
    root.pendingSearchQuery = query;
    root.errorMessage = "";

    var opts = {
      "searxngUrl": root.internetSearchSearxngUrl,
      "searxngJsonMode": root.internetSearchSearxngJsonMode,
      "maxResults": root.internetSearchMaxResults
    };

    var commandData = ProviderLogic.buildSearchCommand(root.internetSearchProvider, query, opts);
    if (!commandData || !commandData.args) {
      Logger.e("AgentsChat", "Web search: invalid command for provider " + root.internetSearchProvider);
      root.isSearchingWeb = false;
      root.isGenerating = false;
      root.errorMessage = "Search provider configuration is invalid. Please check settings.";
      return;
    }

    webSearchProcess.searchProvider = root.internetSearchProvider;
    webSearchProcess.searchQuery = query;
    webSearchProcess.searchOpts = opts;
    webSearchProcess.command = commandData.args;
    webSearchProcess.running = true;
  }

  Process {
    id: webSearchProcess
    property string searchProvider: "duckduckgo"
    property string searchQuery: ""
    property var searchOpts: ({})
    property string searchResultHtml: ""

    stdout: StdioCollector {
      onStreamFinished: {
        webSearchProcess.searchResultHtml = text || "";
      }
    }

    stderr: StdioCollector {
      onStreamFinished: {
        if (text && text.trim() !== "") {
          Logger.e("AgentsChat", "Web search stderr: " + text);
        }
      }
    }

    onExited: function (exitCode, exitStatus) {
      if (root.isManuallyStopped) {
        root.isManuallyStopped = false;
        return;
      }
      root.isSearchingWeb = false;

      var html = webSearchProcess.searchResultHtml;
      var opts = webSearchProcess.searchOpts;

      if (exitCode !== 0 || !html || html.trim() === "") {
        Logger.e("AgentsChat", "Web search failed for: " + webSearchProcess.searchQuery);
        root.isGenerating = false;
        root.errorMessage = "Web search failed. The search engine may be blocking the request. Try again or change the search provider in settings.";
        return;
      }

      var results = ProviderLogic.parseSearchResults(webSearchProcess.searchProvider, html, opts);
      Logger.i("AgentsChat", "Web search returned " + results.length + " results");

      var slot = root.activeSlot;
      var baseSystemPrompt = slot ? root.providerSystemPrompt(slot.providerKey) : ProviderLogic.DEFAULT_SYSTEM_PROMPT;
      var enhancedPrompt = ProviderLogic.buildEnhancedSystemPrompt(baseSystemPrompt, results, webSearchProcess.searchQuery);

      root.sendWithActiveSlot(enhancedPrompt);
    }
  }
}
