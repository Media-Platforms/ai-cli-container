/**
 * Pi extension shipped by ai-cli-container.
 *
 * Adds a "gateway" provider for the LiteLLM gateway at AI_CLI_GATEWAY_URL,
 * authenticated with the virtual key in AI_CLI_GATEWAY_API_KEY.  The launcher
 * sets both only in gateway mode, and start-ai-cli loads this file only when
 * they are set.
 *
 * The provider lists the models that the gateway reports at /v1/models.  A
 * model that Pi's built-in Anthropic, OpenAI, or Google catalog also lists
 * keeps that catalog's details (context window, thinking levels, and so on)
 * and its native API, sent to the route LiteLLM serves for that API.  Any
 * other model uses the OpenAI Chat Completions API with Pi's default details.
 *
 * Pi's built-in providers are left unchanged.  Pi prefers a key stored in
 * ~/.pi/agent/auth.json over a provider's configured key, so pointing the
 * built-in providers at the gateway would send keys stored for them there.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const PROVIDER_ID = "gateway";
const KEY_ENV = "AI_CLI_GATEWAY_API_KEY";
const URL_ENV = "AI_CLI_GATEWAY_URL";

// The built-in providers whose catalogs supply model details, each with the
// path under the gateway's root URL at which LiteLLM serves that API.
const CATALOG_ROUTES: Record<string, string> = {
  anthropic: "",
  openai: "/v1",
  google: "/v1beta",
};

// Pi's defaults for a model it has no details for.
const DEFAULT_MODEL = {
  reasoning: false,
  input: ["text"],
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
  contextWindow: 128000,
  maxTokens: 16384,
};

type ModelEntry = Record<string, unknown>;

// Map each model ID in the built-in catalogs to its catalog entry, with the
// base URL changed to the gateway route for its API.  getBuiltinModels is
// pi-ai's catalog reader, but Pi's extension documentation does not cover
// it, so if a Pi release removes it, every model uses Chat Completions.
async function loadCatalogs(root: string): Promise<Map<string, ModelEntry>> {
  const byId = new Map<string, ModelEntry>();
  let getBuiltinModels: (provider: string) => unknown;
  try {
    ({ getBuiltinModels } = await import("@earendil-works/pi-ai/providers/all"));
  } catch (error) {
    console.error(`ai-cli-gateway: Pi's model catalog is unavailable, so every gateway model uses Chat Completions: ${String(error)}`);
    return byId;
  }
  for (const [provider, path] of Object.entries(CATALOG_ROUTES)) {
    const catalog = getBuiltinModels(provider);
    const entries = Array.isArray(catalog) ? catalog : Object.values(catalog ?? {});
    for (const entry of entries as ModelEntry[]) {
      const { provider: _provider, ...model } = entry;
      if (typeof model.id === "string" && !byId.has(model.id)) {
        byId.set(model.id, { ...model, baseUrl: root + path });
      }
    }
  }
  return byId;
}

export default async function (pi: ExtensionAPI) {
  const root = (process.env[URL_ENV] ?? "").replace(/\/+$/, "");
  const key = process.env[KEY_ENV];
  if (!root || !key) return;

  let ids: string[];
  try {
    const response = await fetch(`${root}/v1/models`, {
      headers: { Authorization: `Bearer ${key}` },
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const payload = (await response.json()) as { data?: Array<{ id?: unknown }> };
    ids = (payload.data ?? []).map((m) => m.id).filter((id): id is string => typeof id === "string");
  } catch (error) {
    console.error(`ai-cli-gateway: could not list models at ${root}/v1/models: ${String(error)}`);
    return;
  }

  const catalog = await loadCatalogs(root);
  pi.registerProvider(PROVIDER_ID, {
    name: "LiteLLM gateway",
    baseUrl: `${root}/v1`,
    apiKey: `$${KEY_ENV}`,
    api: "openai-completions",
    models: ids.map((id) => {
      // LiteLLM model names sometimes carry a provider prefix, such as
      // "anthropic/claude-opus-5-5".  The gateway's own ID is what is sent.
      const known = catalog.get(id) ?? catalog.get(id.slice(id.lastIndexOf("/") + 1));
      return known ? { ...known, id } : { ...DEFAULT_MODEL, id, name: id };
    }),
  });
}
