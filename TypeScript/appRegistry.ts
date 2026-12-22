import type {
  AppSource,
  DesktopItem,
  DesktopState,
  DropPayload,
  ItemKind,
} from "./desktop.types";

export interface OpenerResult {
  ok: boolean;
  itemId: string;
  action: "launch" | "open_folder" | "unsupported";
  channel?: "chromeos_app" | "arc_intent" | "crostini_exec" | "stub_url" | "folder_view";
  target?: string;
  reason?: string;
}

export type OpenerHandler = (item: DesktopItem) => OpenerResult;

export const DEFAULT_TERMINAL_ITEM: DesktopItem = {
  id: "terminal",
  label: "Terminal",
  kind: "app",
  source: "chromeos",
  folder: "Tools",
  pos: { x: 0, y: 0 },
  target: "chrome://terminal",
};

export interface RawAppInput {
  id?: string;
  label: string;
  kind?: ItemKind;
  source?: AppSource;
  folder?: string;
  target?: string;
  x?: number;
  y?: number;
}

export function normalizeAppInput(raw: RawAppInput): DropPayload {
  const source: Exclude<AppSource, "folder"> =
    raw.source && raw.source !== "folder" ? raw.source : "stub";
  const kind: Exclude<ItemKind, "folder"> =
    raw.kind && raw.kind !== "folder"
      ? raw.kind
      : source === "stub"
        ? "url"
        : "app";

  const slug = raw.label
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "") || "item";

  const preferredPos =
    typeof raw.x === "number" && typeof raw.y === "number"
      ? { x: raw.x, y: raw.y }
      : undefined;

  return {
    id: raw.id ?? `${source}:${slug}`,
    label: raw.label.trim(),
    kind,
    source,
    folder: raw.folder ?? "Desktop",
    target: raw.target ?? "",
    preferredPos,
  };
}

export function createDefaultOpenerMap(): Record<AppSource, OpenerHandler> {
  return {
    chromeos: (item) =>
      item.target
        ? {
            ok: true,
            itemId: item.id,
            action: "launch",
            channel: "chromeos_app",
            target: item.target,
          }
        : {
            ok: false,
            itemId: item.id,
            action: "unsupported",
            reason: "Missing ChromeOS app target",
          },

    arc: (item) =>
      item.target
        ? {
            ok: true,
            itemId: item.id,
            action: "launch",
            channel: "arc_intent",
            target: item.target,
          }
        : {
            ok: false,
            itemId: item.id,
            action: "unsupported",
            reason: "Missing ARC package/intent target",
          },

    crostini: (item) =>
      item.target
        ? {
            ok: true,
            itemId: item.id,
            action: "launch",
            channel: "crostini_exec",
            target: item.target,
          }
        : {
            ok: false,
            itemId: item.id,
            action: "unsupported",
            reason: "Missing container command target",
          },

    stub: (item) =>
      item.target
        ? {
            ok: true,
            itemId: item.id,
            action: "launch",
            channel: "stub_url",
            target: item.target,
          }
        : {
            ok: false,
            itemId: item.id,
            action: "unsupported",
            reason: "Stub has no target URI",
          },

    folder: (item) => ({
      ok: true,
      itemId: item.id,
      action: "open_folder",
      channel: "folder_view",
      target: item.id,
    }),
  };
}

export function activateItem(
  state: DesktopState,
  itemId: string,
  openers: Record<AppSource, OpenerHandler> = createDefaultOpenerMap()
): OpenerResult {
  const item = state.items.find((entry) => entry.id === itemId);
  if (!item) {
    return {
      ok: false,
      itemId,
      action: "unsupported",
      reason: `Unknown desktop item: ${itemId}`,
    };
  }
  const handler = openers[item.source];
  if (!handler) {
    return {
      ok: false,
      itemId: item.id,
      action: "unsupported",
      reason: `No opener registered for source: ${item.source}`,
    };
  }
  return handler(item);
}