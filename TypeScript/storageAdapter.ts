import type { DesktopItem, DesktopState, LayoutConfig } from "./desktop.types";
import { syncFolderMirrors } from "./desktopState";
import { DEFAULT_TERMINAL_ITEM } from "./appRegistry";

export interface LegacyFoldersManifest {
  folders?: Record<string, string[]>;
  pinned?: Array<{
    id: string;
    label: string;
    category?: string;
    target?: string;
    kind?: string;
  }>;
  desktop_count?: number;
  layout?: Partial<LayoutConfig>;
  items?: DesktopItem[];
  version?: number;
}

export interface StorageIO {
  readText: (path: string) => Promise<string>;
  writeTextAtomic: (path: string, content: string) => Promise<void>;
}

const DEFAULT_LAYOUT: LayoutConfig = {
  cols: 8,
  rows: 6,
  snap: true,
};

export function createDefaultDesktopState(): DesktopState {
  return syncFolderMirrors({
    layout: { ...DEFAULT_LAYOUT },
    folders: { Desktop: [], Tools: [] },
    items: [{ ...DEFAULT_TERMINAL_ITEM, folder: "Desktop", pos: { x: 0, y: 0 } }],
  });
}

export function parseFoldersManifest(rawJson: string): DesktopState {
  let parsed: LegacyFoldersManifest;
  try {
    parsed = JSON.parse(rawJson) as LegacyFoldersManifest;
  } catch (cause) {
    throw new Error("Desktop manifest is not valid JSON", { cause });
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("Desktop manifest must contain a JSON object");
  }
  if (
    parsed.folders !== undefined &&
    (!parsed.folders ||
      typeof parsed.folders !== "object" ||
      Array.isArray(parsed.folders) ||
      Object.values(parsed.folders).some(
        (labels) => !Array.isArray(labels) || labels.some((label) => typeof label !== "string")
      ))
  ) {
    throw new Error("Desktop manifest folders must map names to string arrays");
  }
  if (parsed.pinned !== undefined && !Array.isArray(parsed.pinned)) {
    throw new Error("Desktop manifest pinned entries must be an array");
  }
  if (
    parsed.pinned?.some(
      (pin) =>
        !pin ||
        typeof pin !== "object" ||
        typeof pin.id !== "string" ||
        typeof pin.label !== "string" ||
        (pin.category !== undefined && typeof pin.category !== "string") ||
        (pin.target !== undefined && typeof pin.target !== "string") ||
        (pin.kind !== undefined && typeof pin.kind !== "string")
    )
  ) {
    throw new Error("Desktop manifest contains an invalid pinned entry");
  }
  if (parsed.items !== undefined && !Array.isArray(parsed.items)) {
    throw new Error("Desktop manifest items must be an array");
  }
  if (
    parsed.layout !== undefined &&
    (!parsed.layout || typeof parsed.layout !== "object" || Array.isArray(parsed.layout))
  ) {
    throw new Error("Desktop manifest layout must be an object");
  }

  const layout: LayoutConfig = {
    cols: typeof parsed.layout?.cols === "number" && Number.isFinite(parsed.layout.cols) && parsed.layout.cols > 0
      ? Math.max(1, Math.floor(parsed.layout.cols))
      : DEFAULT_LAYOUT.cols,
    rows: typeof parsed.layout?.rows === "number" && Number.isFinite(parsed.layout.rows) && parsed.layout.rows > 0
      ? Math.max(1, Math.floor(parsed.layout.rows))
      : DEFAULT_LAYOUT.rows,
    snap: typeof parsed.layout?.snap === "boolean" ? parsed.layout.snap : DEFAULT_LAYOUT.snap,
  };

  let items: DesktopItem[] = Array.isArray(parsed.items) ? [...parsed.items] : [];
  if (items.some((item) => !isDesktopItem(item))) {
    throw new Error("Desktop manifest contains an invalid item");
  }

  if (items.length === 0 && parsed.version !== 2 && Array.isArray(parsed.pinned)) {
    items = parsed.pinned.map((pin, idx) => ({
      id: pin.id,
      label: pin.label,
      kind: pin.kind === "folder" || pin.kind === "file" || pin.kind === "url" ? pin.kind : "app",
      source: "chromeos",
      folder: pin.category ?? "Tools",
      pos: { x: idx % layout.cols, y: Math.floor(idx / layout.cols) },
      target: pin.target,
    }));
  }

  if (items.length === 0 && parsed.version !== 2 && parsed.folders) {
    let slot = 0;
    for (const [folderName, labels] of Object.entries(parsed.folders)) {
      for (const label of labels) {
        items.push({
          id: `${folderName.toLowerCase()}:${label.toLowerCase().replace(/[^a-z0-9]+/g, "-")}`,
          label,
          kind: label.endsWith(".url") ? "url" : "app",
          source: label.endsWith(".url") ? "stub" : "chromeos",
          folder: folderName,
          pos: { x: slot % layout.cols, y: Math.floor(slot / layout.cols) },
        });
        slot++;
      }
    }
  }

  return syncFolderMirrors({
    layout,
    folders: parsed.folders ?? { Desktop: [], Tools: [] },
    items,
  });
}

function isDesktopItem(value: DesktopItem): boolean {
  const validSources = ["chromeos", "arc", "crostini", "stub", "folder"];
  const validKinds = ["app", "file", "url", "folder"];
  return Boolean(
    value &&
      typeof value === "object" &&
      typeof value.id === "string" &&
      value.id.length > 0 &&
      typeof value.label === "string" &&
      validKinds.includes(value.kind) &&
      validSources.includes(value.source) &&
      typeof value.folder === "string" &&
      value.pos &&
      Number.isFinite(value.pos.x) &&
      Number.isFinite(value.pos.y) &&
      (value.target === undefined || typeof value.target === "string") &&
      (value.children === undefined ||
        (Array.isArray(value.children) &&
          value.children.every((id) => typeof id === "string")))
  );
}

export function serializeFoldersManifest(state: DesktopState): LegacyFoldersManifest & {
  desktop_count: number;
} {
  const synced = syncFolderMirrors({
    ...state,
    folders: { ...(state.folders ?? {}) },
    items: [...state.items],
  });

  const pinned = synced.items
    .filter((item) => item.kind === "app")
    .map((item) => ({
      id: item.id,
      label: item.label,
      category: item.folder,
      target: item.target ?? "",
      kind: item.kind,
    }));

  const desktopCount = synced.items.filter((item) => item.folder === "Desktop").length;

  return {
    version: 2,
    layout: synced.layout,
    folders: synced.folders,
    pinned,
    items: synced.items,
    desktop_count: desktopCount,
  };
}

export class DesktopStorageAdapter {
  constructor(
    private readonly manifestPath: string,
    private readonly io: StorageIO
  ) {}

  public async load(): Promise<DesktopState> {
    const raw = await this.io.readText(this.manifestPath);
    return parseFoldersManifest(raw);
  }

  public async save(state: DesktopState): Promise<void> {
    const payload = serializeFoldersManifest(state);
    const json = `${JSON.stringify(payload, null, 2)}\n`;
    await this.io.writeTextAtomic(this.manifestPath, json);
  }
}