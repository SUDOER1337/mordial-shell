.pragma library

// File: Modules/Panels/Dashboard/Pages/AgentsChat/ProviderLogic.js
// =============================================================================
// Agents Chat provider logic: provider registry, request builders, stream and
// model-list parsers, error descriptions, web search and state cache helpers.
//
// Adapted from unified-ai-panel plugin
// Original author: SUDOER1337 (based on j-1in's work)
// Repository: https://github.com/noctalia-dev/noctalia-plugins
// Licensed under MIT License
//
// Provider registry:
//   PROVIDERS                 - Metadata for every supported provider
//   PROVIDER_ORDER            - Stable UI/instantiation order
//   DEFAULT_PROVIDER          - Provider used by fresh installs
//
// Registry helpers:
//   provider(key)             - Metadata object for a provider key
//   providerOrder()           - Copy of PROVIDER_ORDER
//   providerLabel(key)        - Human-readable provider name
//   providerBadgeColor(key)   - Badge color used by the chat header
//   providerKind(key)         - "ollama" or "openai" wire format
//   defaultBaseUrl(key)       - Fallback base URL
//   isKnownProvider(key)      - Whether the key exists in the registry
//
// Endpoints:
//   resolveChatEndpoint()     - Chat completion URL for a provider
//   resolveModelsEndpoint()   - Model list URL for a provider
//
// Requests:
//   buildChatCommand()        - curl args for a streaming chat request
//   buildListCommand()        - curl args for a model list request
//   buildRephraseCommand()    - curl args for the search-query rephrase call
//
// Parsers:
//   parseStream()             - One streamed line -> content/done/raw
//   parseModels()             - Model list payload -> { models, error }
//   parseRephraseResult()     - Rephrase payload -> query string
//
// Errors:
//   describeConnectionError() - stderr text -> user-facing message
//   describeExitCode()        - curl exit code -> user-facing message
//
// State cache:
//   processLoadedState()      - Parse the cached chat state file
//   prepareStateForSave()     - Serialize chat state for the cache file
//
// Web search:
//   buildSearchCommand()      - curl args for the configured search engine
//   parseSearchResults()      - Engine payload -> [{title, url, content}]
//   buildEnhancedSystemPrompt() - System prompt with injected search results
// =============================================================================

// ===================================
// Provider Registry
// ===================================

var DEFAULT_PROVIDER = "llama";

// Used when a provider has no system prompt configured.
var DEFAULT_SYSTEM_PROMPT = "You are a helpful assistant integrated into a Linux desktop shell. Be concise and helpful.";

var PROVIDER_ORDER = ["ollama", "lmstudio", "llama"];

// `kind` selects the wire format. `autoStart` is optional: it lets a provider
// slot bring its server up when model discovery fails with a connection error.
var PROVIDERS = {
  "ollama": {
    "key": "ollama",
    "label": "Ollama",
    "errorLabel": "Ollama server",
    "badgeColor": "#00AA00",
    "kind": "ollama",
    "defaultBaseUrl": "http://localhost:11434",
    "enabledByDefault": false,
    "autoStart": {
      "command": ["ollama", "serve"],
      "notice": "Starting Ollama server...",
      "hints": ["Connection refused", "Failed to connect", "timed out", "timeout"],
      "exitCodes": [7, 28],
      "retryDelayMs": 2000,
      "cooldownMs": 4000
    }
  },
  "lmstudio": {
    "key": "lmstudio",
    "label": "LM Studio",
    "errorLabel": "LM Studio server",
    "badgeColor": "#0066CC",
    "kind": "openai",
    "defaultBaseUrl": "http://localhost:1234/v1/chat/completions",
    "enabledByDefault": false,
    "autoStart": null
  },
  "llama": {
    "key": "llama",
    "label": "llama.cpp",
    "errorLabel": "llama-server",
    "badgeColor": "#B85C00",
    "kind": "openai",
    "defaultBaseUrl": "http://localhost:8080",
    "enabledByDefault": true,
    "autoStart": null
  }
};

/** Look up provider metadata.
 *  @param key - Provider key (e.g. "ollama")
 *  @returns Metadata object, or null when unknown
 */
function provider(key) {
  return PROVIDERS[key] || null;
}

/** @returns A copy of the provider order array. */
function providerOrder() {
  return PROVIDER_ORDER.slice();
}

/** @returns Human-readable provider name (falls back to the raw key). */
function providerLabel(key) {
  var entry = provider(key);
  return entry ? entry.label : key;
}

/** @returns Badge color for the chat header (falls back to neutral gray). */
function providerBadgeColor(key) {
  var entry = provider(key);
  return entry ? entry.badgeColor : "#666666";
}

/** @returns Wire format kind: "ollama" or "openai". */
function providerKind(key) {
  var entry = provider(key);
  return entry ? entry.kind : "openai";
}

/** @returns Fallback base URL for a provider. */
function defaultBaseUrl(key) {
  var entry = provider(key);
  return entry ? entry.defaultBaseUrl : "";
}

/** @returns true when `key` is present in the registry. */
function isKnownProvider(key) {
  return provider(key) !== null;
}

// ===================================
// Endpoint Resolution
// ===================================

/** Strip trailing slashes without touching the protocol separator.
 *  @param value - URL string
 *  @returns URL without trailing slashes
 */
function stripTrailingSlashes(value) {
  return (value || "").replace(/\/+$/, "");
}

/** Resolve the chat completions endpoint for a provider.
 *  @param key - Provider key
 *  @param baseUrl - Configured base URL (may be empty)
 *  @returns Absolute chat endpoint
 */
function resolveChatEndpoint(key, baseUrl) {
  var entry = provider(key);
  var endpoint = (baseUrl || "").trim();
  if (endpoint === "" && entry) {
    endpoint = entry.defaultBaseUrl;
  }
  if (!entry) {
    return endpoint;
  }

  if (entry.kind === "ollama") {
    if (endpoint.includes("/api/chat") || endpoint.includes("/v1/chat/completions")) {
      return endpoint;
    }
    return stripTrailingSlashes(endpoint) + "/api/chat";
  }

  if (endpoint.includes("/v1/chat/completions")) {
    return endpoint;
  }
  endpoint = stripTrailingSlashes(endpoint);
  if (endpoint.endsWith("/v1")) {
    return endpoint + "/chat/completions";
  }
  return endpoint + "/v1/chat/completions";
}

/** Resolve the model list endpoint for a provider.
 *  @param key - Provider key
 *  @param baseUrl - Configured base URL (may be empty)
 *  @returns Absolute model list endpoint
 */
function resolveModelsEndpoint(key, baseUrl) {
  var entry = provider(key);
  var endpoint = (baseUrl || "").trim();
  if (endpoint === "" && entry) {
    endpoint = entry.defaultBaseUrl;
  }
  if (!entry) {
    return endpoint;
  }

  if (entry.kind === "ollama") {
    if (endpoint.includes("/api/tags")) {
      return endpoint;
    }
    return stripTrailingSlashes(endpoint) + "/api/tags";
  }

  if (endpoint.includes("/v1/models")) {
    return endpoint;
  }
  if (endpoint.includes("/v1/chat/completions")) {
    return endpoint.replace("/v1/chat/completions", "/v1/models");
  }
  endpoint = stripTrailingSlashes(endpoint);
  if (endpoint.endsWith("/v1")) {
    return endpoint + "/models";
  }
  return endpoint + "/v1/models";
}

// ===================================
// Request Builders
// ===================================

/** Build a streaming chat request.
 *  @param key - Provider key
 *  @param baseUrl - Configured base URL
 *  @param model - Model identifier
 *  @param systemPrompt - Optional system prompt
 *  @param history - [{role, content}] conversation turns
 *  @param temperature - Sampling temperature
 *  @returns {url, payload, args} curl invocation
 */
function buildChatCommand(key, baseUrl, model, systemPrompt, history, temperature) {
  var messages = [];

  if (systemPrompt && systemPrompt.trim() !== "") {
    messages.push({
      "role": "system",
      "content": systemPrompt
    });
  }

  for (var i = 0; i < history.length; i++) {
    messages.push(history[i]);
  }

  var payload = {
    "model": model,
    "messages": messages,
    "temperature": temperature,
    "stream": true
  };

  var endpoint = resolveChatEndpoint(key, baseUrl);
  var args = ["curl", "-s", "-S", "--no-buffer", "-X", "POST", "-H", "Content-Type: application/json"];
  args.push("-d", JSON.stringify(payload));
  args.push(endpoint);

  return {
    "url": endpoint,
    "payload": JSON.stringify(payload),
    "args": args
  };
}

/** Build a model list request.
 *  @param key - Provider key
 *  @param baseUrl - Configured base URL
 *  @returns {url, args} curl invocation
 */
function buildListCommand(key, baseUrl) {
  var endpoint = resolveModelsEndpoint(key, baseUrl);
  return {
    "url": endpoint,
    "args": ["curl", "-s", "-S", "--connect-timeout", "3", "--max-time", "10", "-f", endpoint]
  };
}

/** Build the non-streaming call that turns a follow-up into a search query.
 *  @param key - Provider key
 *  @param baseUrl - Configured base URL
 *  @param model - Model identifier
 *  @param chatHistory - Previous conversation turns
 *  @param question - Follow-up question to rephrase
 *  @returns {url, payload, args} curl invocation
 */
function buildRephraseCommand(key, baseUrl, model, chatHistory, question) {
  var chatHistoryText = "";
  for (var i = 0; i < chatHistory.length; i++) {
    var role = chatHistory[i].role === "user" ? "User" : "Assistant";
    chatHistoryText += role + ": " + chatHistory[i].content + "\n";
  }

  var rephrasePrompt =
    "You will rephrase follow-up questions into concise, standalone search queries optimized for internet search engines. " +
    "Transform conversational questions into keyword-focused search terms by removing unnecessary words, question formats, " +
    "and context dependencies while preserving the core information need.\n\n" +
    "ONLY RETURN QUERY WITHOUT ANY TEXT\n\n" +
    "Examples:\n" +
    "Follow-up question: What are the symptoms of a heart attack?\n" +
    "heart attack symptoms\n\n" +
    "Follow-up question: Where is the upcoming Olympics being held?\n" +
    "upcoming Olympics location\n\n" +
    "Follow-up question: How does photosynthesis work in plants?\n" +
    "photosynthesis process plants\n\n" +
    "Follow-up question: What's the current stock price of Apple?\n" +
    "Apple stock price today\n\n" +
    "Previous Conversation:\n" +
    (chatHistoryText.trim() || "(no previous conversation)") +
    "\n\nFollow-up question: " + question;

  var payload = {
    "model": model,
    "messages": [{ "role": "user", "content": rephrasePrompt }],
    "temperature": 0,
    "stream": false
  };

  var endpoint = resolveChatEndpoint(key, baseUrl);
  var args = ["curl", "-s", "-S", "--connect-timeout", "10", "--max-time", "15",
    "-X", "POST", "-H", "Content-Type: application/json",
    "-d", JSON.stringify(payload),
    endpoint
  ];

  return {
    "url": endpoint,
    "payload": JSON.stringify(payload),
    "args": args
  };
}

// ===================================
// Stream Parsers
// ===================================

/** Parse a single streamed line from an Ollama server.
 *  Handles both Ollama's native JSON lines and OpenAI-style SSE chunks, which
 *  Ollama also emits on its /v1 compatibility endpoint.
 *  @param line - One trimmed output line
 *  @returns {content}|{done}|{raw}|null
 */
function parseOllamaStream(line) {
  if (line === "") {
    return null;
  }

  try {
    var json = JSON.parse(line);
    if (json.message && json.message.content) {
      if (json.done) {
        return { done: true };
      }
      return { content: json.message.content };
    } else if (line.startsWith("data: ")) {
      var jsonStr = line.substring(6).trim();
      if (jsonStr === "[DONE]") {
        return { done: true };
      }

      var sseJson = JSON.parse(jsonStr);
      if (sseJson.choices && sseJson.choices[0]) {
        if (sseJson.choices[0].delta && sseJson.choices[0].delta.content) {
          return { content: sseJson.choices[0].delta.content };
        } else if (sseJson.choices[0].message && sseJson.choices[0].message.content) {
          return { content: sseJson.choices[0].message.content };
        }
      }
    }
  } catch (e) {
    return { raw: line };
  }

  return { raw: line };
}

/** Parse a single streamed line from an OpenAI-compatible server.
 *  @param line - One trimmed output line
 *  @returns {content}|{done}|{raw}|null
 */
function parseOpenAiStream(line) {
  if (line === "") {
    return null;
  }

  try {
    if (line.startsWith("data: ")) {
      var jsonStr = line.substring(6).trim();
      if (jsonStr === "[DONE]") {
        return { done: true };
      }
      var json = JSON.parse(jsonStr);
      if (json.choices && json.choices[0]) {
        if (json.choices[0].delta && json.choices[0].delta.content) {
          return { content: json.choices[0].delta.content };
        }
        if (json.choices[0].message && json.choices[0].message.content) {
          return { content: json.choices[0].message.content };
        }
      }
    } else {
      var directJson = JSON.parse(line);
      if (directJson.choices && directJson.choices[0]) {
        if (directJson.choices[0].delta && directJson.choices[0].delta.content) {
          return { content: directJson.choices[0].delta.content };
        }
        if (directJson.choices[0].message && directJson.choices[0].message.content) {
          return { content: directJson.choices[0].message.content };
        }
      }
    }
  } catch (e) {
    return { raw: line };
  }

  return { raw: line };
}

/** Parse one streamed line for the provider's wire format.
 *  @param key - Provider key
 *  @param data - Raw line from stdout
 *  @returns {content}|{done}|{raw}|null
 */
function parseStream(key, data) {
  if (!data) {
    return null;
  }
  var line = data.trim();
  if (line === "") {
    return null;
  }
  if (providerKind(key) === "ollama") {
    return parseOllamaStream(line);
  }
  return parseOpenAiStream(line);
}

// ===================================
// Model List Parsers
// ===================================

/** Parse an Ollama model list payload (tolerates trailing log noise).
 *  @param responseText - Raw /api/tags response
 *  @returns {models, error}
 */
function parseOllamaModels(responseText) {
  try {
    var cleanText = responseText.trim();
    var jsonEnd = cleanText.lastIndexOf("}");
    if (jsonEnd > 0) {
      var modelsEnd = cleanText.lastIndexOf("]}");
      if (modelsEnd > 0 && modelsEnd > jsonEnd - 10) {
        cleanText = cleanText.substring(0, modelsEnd + 2);
      } else {
        cleanText = cleanText.substring(0, jsonEnd + 1);
      }
    }

    if (!cleanText.startsWith("{") || !cleanText.endsWith("}")) {
      return { models: [], error: "Invalid JSON format" };
    }

    var response = JSON.parse(cleanText);
    if (!response || !response.models || !Array.isArray(response.models)) {
      return { models: [], error: "No models array in response" };
    }

    var models = response.models.map(function (model) {
      if (!model || !model.name) {
        return null;
      }
      return {
        "name": model.name,
        "display": model.name.split(":")[0] || model.name,
        "tag": model.name.split(":")[1] || "latest",
        "size": model.size || 0,
        "modified": model.modified_at || ""
      };
    }).filter(function (model) {
      return model !== null;
    });

    return { models: models, error: "" };
  } catch (e) {
    return {
      models: [],
      error: "Failed to parse model list: " + (e.toString() || "Unknown error")
    };
  }
}

/** Parse an OpenAI-compatible model list payload.
 *  @param responseText - Raw /v1/models response
 *  @returns {models, error}
 */
function parseOpenAiModels(responseText) {
  try {
    var response = JSON.parse(responseText.trim());
    if (!response || !response.data || !Array.isArray(response.data)) {
      return { models: [], error: "No data array in response" };
    }

    var models = response.data.map(function (model) {
      if (!model || !model.id) {
        return null;
      }
      return {
        "name": model.id,
        "display": model.id,
        "tag": model.parameter_size ? (model.parameter_size / 1e9).toFixed(2) + "B" : "default",
        "size": model.size || 0,
        "modified": model.created_at || model.created || ""
      };
    }).filter(function (model) {
      return model !== null;
    });

    return { models: models, error: "" };
  } catch (e) {
    return {
      models: [],
      error: "Failed to parse model list: " + (e.toString() || "Unknown error")
    };
  }
}

/** Parse a model list payload for the provider's wire format.
 *  @param key - Provider key
 *  @param responseText - Raw response body
 *  @returns {models, error}
 */
function parseModels(key, responseText) {
  if (!responseText || typeof responseText !== "string") {
    return { models: [], error: "Invalid response text" };
  }
  if (providerKind(key) === "ollama") {
    return parseOllamaModels(responseText);
  }
  return parseOpenAiModels(responseText);
}

/** Extract the rephrased query from a non-streaming chat response.
 *  @param responseText - Raw response body
 *  @returns Query string, or "" when it cannot be parsed
 */
function parseRephraseResult(responseText) {
  if (!responseText) return "";
  try {
    var json = JSON.parse(responseText.trim());
    if (json.message && json.message.content) {
      return json.message.content.trim();
    }
    if (json.choices && json.choices[0]) {
      if (json.choices[0].message && json.choices[0].message.content) {
        return json.choices[0].message.content.trim();
      }
    }
  } catch (e) {}
  return "";
}

// ===================================
// Error Descriptions
// ===================================

/** Map curl stderr text to a user-facing connection message.
 *  @param key - Provider key
 *  @param stderrText - Raw stderr
 *  @param baseUrl - Configured base URL (for the message)
 *  @returns Human-readable error
 */
function describeConnectionError(key, stderrText, baseUrl) {
  var entry = provider(key);
  var label = entry ? entry.errorLabel : "Provider";
  var text = (stderrText || "").trim();

  if (text.includes("Connection refused")) {
    return "Connection refused: " + label + " is not running.";
  }
  if (text.includes("Failed to connect")) {
    return "Connection failed: Unable to reach " + label + (baseUrl ? " at " + baseUrl : "") + ".";
  }
  if (text.includes("timeout")) {
    return "Connection timeout: " + label + " not responding.";
  }
  return label + " error: " + text;
}

/** Map a curl exit code to a user-facing message.
 *  @param key - Provider key
 *  @param exitCode - curl exit code
 *  @returns Human-readable error
 */
function describeExitCode(key, exitCode) {
  var entry = provider(key);
  var label = entry ? entry.errorLabel : "Provider";

  if (exitCode === 22) {
    return "HTTP error 404: Invalid " + label + " API endpoint.";
  }
  if (exitCode === 7) {
    return "Connection failed: Unable to connect to " + label + ".";
  }
  if (exitCode === 28) {
    return "Connection timeout: " + label + " not responding.";
  }
  return label + " not running (exit code: " + exitCode + ").";
}

// ===================================
// Shared State Management
// ===================================

/** Parse the cached chat state file.
 *  @param content - Raw JSON from the cache file
 *  @returns Parsed state, null for an empty file, or {error}
 */
function processLoadedState(content) {
  if (!content || content.trim() === "") {
    return null;
  }
  try {
    var cached = JSON.parse(content);
    return {
      messages: cached.messages || [],
      activeTab: cached.activeTab || "ai",
      chatInputText: cached.chatInputText || "",
      chatInputCursorPosition: cached.chatInputCursorPosition || 0
    };
  } catch (e) {
    return { error: e.toString() };
  }
}

/** Serialize chat state for the cache file, trimming old history.
 *  @param messages - Full message list
 *  @param activeTab - Active dashboard tab id
 *  @param maxHistory - Maximum messages to persist
 *  @param chatInputText - Draft input text
 *  @param chatInputCursorPosition - Draft cursor position
 *  @returns JSON string
 */
function prepareStateForSave(messages, activeTab, maxHistory, chatInputText, chatInputCursorPosition) {
  var maxLog = maxHistory || 100;
  var toSave = messages.slice(-maxLog);

  return JSON.stringify({
    messages: toSave,
    activeTab: activeTab,
    chatInputText: chatInputText || "",
    chatInputCursorPosition: chatInputCursorPosition || 0,
    timestamp: Math.floor(Date.now() / 1000)
  }, null, 2);
}

// ===================================
// Web Search: DuckDuckGo (scrape, no API key)
// ===================================

function buildDuckDuckGoSearchCommand(query) {
  return {
    "args": ["curl", "-s", "-S", "--connect-timeout", "5", "--max-time", "10",
      "-L", "https://html.duckduckgo.com/html/?q=" + encodeURIComponent(query)]
  };
}

function parseDuckDuckGoResults(html, maxResults) {
  var results = [];
  if (!html) return results;

  var parts = html.split('class="results_links_deep"');
  for (var i = 1; i < parts.length && results.length < maxResults; i++) {
    var block = parts[i];

    var titleMatch = block.match(/<a[^>]*class="result__a"[^>]*>([\s\S]*?)<\/a>/i);
    var title = titleMatch ? titleMatch[1].replace(/<[^>]*>/g, "").trim() : "";
    if (title === "") continue;

    var snippetMatch = block.match(/<a[^>]*class="result__snippet"[^>]*href="([^"]*)"[^>]*>([\s\S]*?)<\/a>/i);
    if (!snippetMatch) continue;

    var rawUrl = snippetMatch[1];
    var content = snippetMatch[2].replace(/<[^>]*>/g, "").trim();

    var url = rawUrl;
    if (url.indexOf("uddg=") !== -1) {
      var urlParts = url.split("uddg=");
      if (urlParts.length > 1) {
        try {
          url = decodeURIComponent(urlParts[1].split("&")[0]);
        } catch (e) {}
      }
    } else if (url.indexOf("//") === 0) {
      url = "https:" + url;
    }

    results.push({ "title": title, "url": url, "content": content });
  }

  return results;
}

// ===================================
// Web Search: SearXNG (self-hosted, JSON or HTML)
// ===================================

function buildSearxngSearchCommand(instanceUrl, query, jsonMode) {
  var baseUrl = instanceUrl.trim();
  if (baseUrl === "") return null;

  if (baseUrl.endsWith("/")) baseUrl = baseUrl.slice(0, -1);

  var url;
  if (jsonMode) {
    url = baseUrl + "/search?q=" + encodeURIComponent(query) + "&format=json";
  } else {
    url = baseUrl + "/search?q=" + encodeURIComponent(query);
  }

  return {
    "args": ["curl", "-s", "-S", "--connect-timeout", "5", "--max-time", "10", "-L", url],
    "jsonMode": jsonMode
  };
}

function parseSearxngResults(text, maxResults, jsonMode) {
  var results = [];
  if (!text) return results;

  if (jsonMode) {
    try {
      var json = JSON.parse(text);
      if (json.results && Array.isArray(json.results)) {
        for (var i = 0; i < json.results.length && results.length < maxResults; i++) {
          var r = json.results[i];
          if (r.title || r.content) {
            results.push({
              "title": r.title || "",
              "url": r.url || "",
              "content": r.content || ""
            });
          }
        }
      }
    } catch (e) {}
  } else {
    var parts = text.split(/<article[\s>]/gi);
    for (var i = 1; i < parts.length && results.length < maxResults; i++) {
      var block = parts[i];

      var titleMatch = block.match(/<h3[^>]*>([\s\S]*?)<\/h3>/i);
      var title = titleMatch ? titleMatch[1].replace(/<[^>]*>/g, "").trim() : "";

      var urlMatch = block.match(/href="(https?:\/\/[^"]+)"/i);
      var url = urlMatch ? urlMatch[1] : "";

      var contentMatch = block.match(/<p[^>]*>([\s\S]*?)<\/p>/i);
      var content = contentMatch ? contentMatch[1].replace(/<[^>]*>/g, "").trim() : "";

      if (title !== "" || content !== "") {
        results.push({ "title": title, "url": url, "content": content });
      }
    }
  }

  return results;
}

// ===================================
// Web Search: StartPage (scrape, no API key)
// ===================================

function buildStartPageSearchCommand(query) {
  return {
    "args": ["curl", "-s", "-S", "--connect-timeout", "5", "--max-time", "10",
      "-L", "https://www.startpage.com/sp/search?query=" + encodeURIComponent(query)]
  };
}

function parseStartPageResults(html, maxResults) {
  var results = [];
  if (!html) return results;

  var parts = html.split(/class="[^"]*w-gl__result[^"]*"/gi);
  for (var i = 1; i < parts.length && results.length < maxResults; i++) {
    var block = parts[i];

    var titleMatch = block.match(/<a[^>]*>([\s\S]*?)<\/a>/i);
    var title = titleMatch ? titleMatch[1].replace(/<[^>]*>/g, "").trim() : "";
    if (title === "") continue;

    var urlMatch = block.match(/href="(https?:\/\/[^"]+)"/i);
    var url = urlMatch ? urlMatch[1] : "";

    var contentMatch = block.match(/<p[^>]*class="[^"]*w-gl__description[^"]*"[^>]*>([\s\S]*?)<\/p>/i);
    var content = contentMatch ? contentMatch[1].replace(/<[^>]*>/g, "").trim() : "";

    if (title !== "" || content !== "") {
      results.push({ "title": title, "url": url, "content": content });
    }
  }

  return results;
}

// ===================================
// Search Dispatcher
// ===================================

function buildSearchCommand(provider, query, opts) {
  opts = opts || {};
  switch (provider) {
    case "duckduckgo":
      return buildDuckDuckGoSearchCommand(query);
    case "searxng":
      return buildSearxngSearchCommand(opts.searxngUrl || "", query, opts.searxngJsonMode !== false);
    case "startpage":
      return buildStartPageSearchCommand(query);
    default:
      return buildDuckDuckGoSearchCommand(query);
  }
}

function parseSearchResults(provider, text, opts) {
  opts = opts || {};
  var maxResults = opts.maxResults || 5;
  switch (provider) {
    case "duckduckgo":
      return parseDuckDuckGoResults(text, maxResults);
    case "searxng":
      return parseSearxngResults(text, maxResults, opts.searxngJsonMode !== false);
    case "startpage":
      return parseStartPageResults(text, maxResults);
    default:
      return parseDuckDuckGoResults(text, maxResults);
  }
}

// ===================================
// Enhanced System Prompt Builder
// ===================================

function buildEnhancedSystemPrompt(basePrompt, results, query) {
  if (!results || results.length === 0) {
    return basePrompt;
  }

  var now = new Date();
  var dateStr = now.toLocaleDateString("en-US", {
    "weekday": "long", "year": "numeric", "month": "long", "day": "numeric"
  });
  var timeStr = now.toLocaleTimeString("en-US", {
    "hour": "2-digit", "minute": "2-digit"
  });

  var searchResultsXml = "";
  for (var i = 0; i < results.length; i++) {
    var r = results[i];
    var source = r.url ? r.url : "result";
    searchResultsXml += '<result source="' + source.replace(/</g, "<") + '" id="' + i + '">';
    searchResultsXml += (r.content || r.title || "").replace(/</g, "<");
    searchResultsXml += "</result>\n";
  }

  var enhancedPrompt = basePrompt;
  if (enhancedPrompt !== "") enhancedPrompt += "\n\n";

  enhancedPrompt +=
    "Current date and time: " + dateStr + " at " + timeStr + "\n\n" +
    "Web search results for \"" + query.replace(/</g, "<") + "\":\n" +
    "<search-results>\n" +
    searchResultsXml +
    "</search-results>\n\n" +
    "Use the search results above as context for your response. " +
    "When you use information from a specific source, cite it with the source URL.";

  return enhancedPrompt;
}
