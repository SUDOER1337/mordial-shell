// File: Modules/Panels/Dashboard/Pages/AgentsChat/ProviderSlot.qml
// =============================================================================
// One live Agents Chat provider: model discovery, streaming chat request, and the
// provider-specific error handling. Created lazily by AgentsChatMain's Instantiator
// for every *enabled* provider, so a disabled provider costs nothing at all
// (no processes, no timers, no polling).
//
// Functions:
//   refreshModels()        - Force a model list fetch (manual refresh)
//   ensureModels()         - Fetch models only if the list is still empty
//   send(history, prompt)  - Start a streaming chat request
//   abort()                - Cancel any in-flight model or chat request
//
// Internals:
//   runModelLoad(reset)    - Shared body for refreshModels/ensureModels
//   handleModelPayload()   - Parse a model list response
//   handleModelStderr()    - Map stderr, maybe auto-start the server
//   handleModelExit()      - Map a failed model list exit code
//   maybeAutoStart()       - Start a server for providers that support it
//   hintsConnectionError() - Whether stderr matches auto-start hints
//   handleStreamLine()     - Parse one streamed chat line
//   handleChatStderr()     - Map chat stderr to an error message
//   handleChatExit()       - Finalize a chat request
//
// Signals:
//   chunk(text)            - A streamed content fragment
//   finished(fullText)     - Request completed successfully
//   failed(message)        - Request failed with a user-facing message
// =============================================================================

import QtQuick
import Quickshell
import Quickshell.Io
import "ProviderLogic.js" as ProviderLogic
import qs.Commons
import qs.Services.UI

// Non-visual root so the Process/Timer children below are legal: plain
// QtObject has no default property.
Scope {
  id: root

  // === Identity & configuration (bound by AgentsChatMain) ===
  required property string providerKey
  property bool isActive: false
  property string baseUrl: ""
  property string model: ""
  property real temperature: 0.7
  property string systemPrompt: ""

  // === Provider metadata ===
  readonly property var meta: ProviderLogic.provider(providerKey) || ({})
  readonly property string kind: meta.kind || "openai"
  readonly property string label: meta.label || providerKey
  readonly property var autoStartConfig: meta.autoStart || null

  // === Model discovery state ===
  property var availableModels: []
  property bool isLoadingModels: false
  property string modelLoadError: ""
  property bool isStarting: false
  property bool autoStartAttempted: false

  // === Chat state ===
  property bool isGenerating: false
  property string responseBuffer: ""
  property string errorMessage: ""
  property bool _ready: false

  signal chunk(string text)
  signal finished(string fullText)
  signal failed(string message)

  // === Lifecycle ===

  Component.onCompleted: {
    _ready = true;
    if (isActive) {
      ensureModels();
    }
  }

  // Abort everything when the provider is disabled: the Instantiator destroys
  // this object as soon as its settings flag flips.
  Component.onDestruction: {
    isGenerating = false;
    modelListProcess.running = false;
    chatProcess.running = false;
    retryTimer.stop();
    cooldownTimer.stop();
  }

  onIsActiveChanged: {
    if (isActive) {
      ensureModels();
    }
  }

  // A changed URL invalidates the cached list; only refetch for the provider
  // that is actually in use.
  onBaseUrlChanged: {
    if (!_ready) {
      return;
    }
    availableModels = [];
    modelLoadError = "";
    if (isActive) {
      ensureModels();
    }
  }

  // === Model Discovery ===

  /** Force a model list fetch, resetting the one-shot auto-start guard. */
  function refreshModels() {
    runModelLoad(true);
  }

  /** Fetch models only when nothing is cached yet. */
  function ensureModels() {
    if (availableModels.length === 0 && !isLoadingModels) {
      runModelLoad(false);
    }
  }

  /** Shared model list loader.
  *  @param resetAutoStart - Allow a new server auto-start attempt
  */
  function runModelLoad(resetAutoStart) {
    if (isLoadingModels || modelListProcess.running) {
      return;
    }
    if (resetAutoStart) {
      autoStartAttempted = false;
    }

    isLoadingModels = true;
    modelLoadError = "";
    var commandData = ProviderLogic.buildListCommand(providerKey, baseUrl);
    modelListProcess.command = commandData.args;
    modelListProcess.running = true;
  }

  /** Parse the model list payload, or report an empty response.
  *  @param text - Raw stdout
  */
  function handleModelPayload(text) {
    isLoadingModels = false;

    if (!text || text.trim() === "") {
      modelLoadError = "No response from " + label + ". Is the server running?";
      maybeAutoStart("empty_response");
      return;
    }

    var result = ProviderLogic.parseModels(providerKey, text);
    if (result.error) {
      modelLoadError = result.error;
      Logger.e("AgentsChat", label + ": failed to load models: " + result.error);
      return;
    }

    availableModels = result.models.map(function (entry) {
      return entry.name;
    });
    modelLoadError = "";
    Logger.i("AgentsChat", label + ": loaded " + availableModels.length + " models");
  }

  /** Map model discovery stderr and trigger auto-start when applicable.
  *  @param text - Raw stderr
  */
  function handleModelStderr(text) {
    isLoadingModels = false;
    if (!text || text.trim() === "") {
      return;
    }

    modelLoadError = ProviderLogic.describeConnectionError(providerKey, text, baseUrl);
    Logger.e("AgentsChat", label + " model list stderr: " + text);

    if (hintsConnectionError(text)) {
      maybeAutoStart("model_list_connection_error");
    }
  }

  /** Map a failed model list exit code.
  *  @param exitCode - curl exit code
  */
  function handleModelExit(exitCode) {
    if (exitCode === 0) {
      return;
    }
    isLoadingModels = false;
    if (modelLoadError === "") {
      modelLoadError = ProviderLogic.describeExitCode(providerKey, exitCode);
    }

    if (autoStartConfig && autoStartConfig.exitCodes.indexOf(exitCode) !== -1) {
      maybeAutoStart("model_list_exit_" + exitCode);
    }
  }

  /** Whether stderr contains one of the provider's auto-start hints.
  *  @param text - Raw stderr
  *  @returns true when the server looks down
  */
  function hintsConnectionError(text) {
    if (!autoStartConfig || !autoStartConfig.hints) {
      return false;
    }
    for (var i = 0; i < autoStartConfig.hints.length; i++) {
      if (text.includes(autoStartConfig.hints[i])) {
        return true;
      }
    }
    return false;
  }

  /** Start the provider's server once per manual refresh.
  *  @param reason - Short reason used for logging
  */
  function maybeAutoStart(reason) {
    if (!autoStartConfig || autoStartAttempted) {
      return;
    }
    autoStartAttempted = true;
    isStarting = true;
    Logger.i("AgentsChat", "Starting " + label + " (" + reason + ")");
    ToastService.showNotice(autoStartConfig.notice);

    try {
      Quickshell.execDetached(autoStartConfig.command);
      retryTimer.restart();
      cooldownTimer.restart();
    } catch (e) {
      isStarting = false;
      modelLoadError = "Failed to start " + label + " automatically.";
      Logger.e("AgentsChat", "Failed to start " + label + ": " + e);
      ToastService.showError(modelLoadError);
    }
  }

  // === Chat Requests ===

  /** Start a streaming chat request with this provider's configuration.
  *  @param history - [{role, content}] conversation
  *  @param promptOverride - Optional system prompt (e.g. search-enhanced)
  */
  function send(history, promptOverride) {
    if (isGenerating) {
      return;
    }
    if (!model || model.trim() === "") {
      // Never leave the caller waiting on a request that cannot start.
      root.failed("No model selected for " + label + ".");
      return;
    }

    var systemPromptToUse = (promptOverride && promptOverride.trim() !== "") ? promptOverride : systemPrompt;
    responseBuffer = "";
    errorMessage = "";
    isGenerating = true;

    var commandData = ProviderLogic.buildChatCommand(providerKey, baseUrl, model, systemPromptToUse, history, temperature);
    Logger.i("AgentsChat", label + ": chat endpoint=" + commandData.url);
    chatProcess.buffer = "";
    chatProcess.command = commandData.args;
    chatProcess.running = true;
  }

  /** Cancel an in-flight chat request without touching the UI state. */
  function abort() {
    if (!isGenerating && !chatProcess.running) {
      return;
    }
    isGenerating = false;
    chatProcess.running = false;
    responseBuffer = "";
  }

  /** Parse one streamed line, accumulating content fragments.
  *  @param data - Raw stdout line
  */
  function handleStreamLine(data) {
    var result = ProviderLogic.parseStream(providerKey, data);
    if (!result) {
      return;
    }

    if (result.content) {
      responseBuffer += result.content;
      root.chunk(result.content);
    } else if (result.raw) {
      // Error payloads (a JSON object instead of a stream) arrive here; keep
      // buffering until the object parses so the message can be surfaced.
      chatProcess.buffer += result.raw;
      try {
        var errorJson = JSON.parse(chatProcess.buffer);
        if (errorJson.error) {
          errorMessage = errorJson.error.message || "API error";
        }
        chatProcess.buffer = "";
      } catch (e) {}
    }
  }

  /** Map chat stderr to an error message.
  *  @param text - Raw stderr
  */
  function handleChatStderr(text) {
    if (!isGenerating || !text || text.trim() === "") {
      return;
    }
    errorMessage = ProviderLogic.describeConnectionError(providerKey, text, baseUrl);
    Logger.e("AgentsChat", label + " stderr: " + text);
  }

  /** Finalize a chat request, emitting finished or failed.
  *  @param exitCode - curl exit code
  */
  function handleChatExit(exitCode) {
    if (!isGenerating) {
      return;
    }

    isGenerating = false;
    var text = responseBuffer;

    if (exitCode !== 0 && text.trim() === "") {
      if (errorMessage === "") {
        errorMessage = ProviderLogic.describeExitCode(providerKey, exitCode);
      }
      root.failed(errorMessage);
      return;
    }

    responseBuffer = "";
    root.finished(text);
  }

  // === Processes ===

  Process {
    id: modelListProcess

    stdout: StdioCollector {
      onStreamFinished: root.handleModelPayload(text)
    }

    stderr: StdioCollector {
      onStreamFinished: root.handleModelStderr(text)
    }

    onExited: function (exitCode, exitStatus) {
      root.handleModelExit(exitCode);
    }
  }

  Process {
    id: chatProcess
    property string buffer: ""

    stdout: SplitParser {
      onRead: function (data) {
        root.handleStreamLine(data);
      }
    }

    stderr: StdioCollector {
      onStreamFinished: root.handleChatStderr(text)
    }

    onExited: function (exitCode, exitStatus) {
      root.handleChatExit(exitCode);
    }
  }

  Timer {
    id: retryTimer
    interval: root.autoStartConfig ? root.autoStartConfig.retryDelayMs : 2000
    repeat: false
    onTriggered: root.runModelLoad(false)
  }

  Timer {
    id: cooldownTimer
    interval: root.autoStartConfig ? root.autoStartConfig.cooldownMs : 4000
    repeat: false
    onTriggered: root.isStarting = false
  }
}
