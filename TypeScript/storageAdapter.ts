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
    items: [{ ...DEFAULT_TERMINAL_ITEM, pos: { x: 0, y: 0 } }],
  });
}

export function parseFoldersManifest(rawJson: string): DesktopState {
  let parsed: LegacyFoldersManifest;
  try {
    parsed = JSON.parse(rawJson) as LegacyFoldersManifest;
  } catch {
    return createDefaultDesktopState();
  }

  const layout: LayoutConfig = {
    cols: typeof parsed.layout?.cols === "number" && parsed.layout.cols > 0 ? parsed.layout.cols : DEFAULT_LAYOUT.cols,
    rows: typeof parsed.layout?.rows === "number" && parsed.layout.rows > 0 ? parsed.layout.rows : DEFAULT_LAYOUT.rows,
    snap: typeof parsed.layout?.snap === "boolean" ? parsed.layout.snap : DEFAULT_LAYOUT.snap,
  };

  let items: DesktopItem[] = Array.isArray(parsed.items) ? [...parsed.items] : [];

  if (items.length === 0 && Array.isArray(parsed.pinned)) {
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

  if (items.length === 0 && parsed.folders) {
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

  if (items.length === 0) {
    return createDefaultDesktopState();
  }

  return syncFolderMirrors({
    layout,
    folders: parsed.folders ?? { Desktop: [], Tools: [] },
    items,
  });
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
    try {
      const raw = await this.io.readText(this.manifestPath);
      return parseFoldersManifest(raw);
    } catch {
      return createDefaultDesktopState();
    }
  }

  public async save(state: DesktopState): Promise<void> {
    const payload = serializeFoldersManifest(state);
    const json = `${JSON.stringify(payload, null, 2)}\n`;
    await this.io.writeTextAtomic(this.manifestPath, json);
  }
}