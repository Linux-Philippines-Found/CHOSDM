import type {
  AppSource,
  DesktopItem,
  DesktopState,
  DropPayload,
  GridPos,
  ItemKind,
  LayoutConfig,
} from "./desktop.types";

export type { DropPayload } from "./desktop.types";

export interface MoveOptions {
  mergeIntoFolder?: boolean;
  folderName?: string;
}

export function clampPos(pos: GridPos, layout: LayoutConfig): GridPos {
  const maxX = Math.max(0, Math.floor(layout.cols) - 1);
  const maxY = Math.max(0, Math.floor(layout.rows) - 1);
  return {
    x: Math.max(0, Math.min(maxX, Math.round(Number.isFinite(pos.x) ? pos.x : 0))),
    y: Math.max(0, Math.min(maxY, Math.round(Number.isFinite(pos.y) ? pos.y : 0))),
  };
}

export function findNextFreeSlot(state: DesktopState, folder = "Desktop"): GridPos | null {
  const occupied = new Set(
    state.items
      .filter((item) => item.folder === folder)
      .map((i) => `${i.pos.x},${i.pos.y}`)
  );

  for (let x = 0; x < Math.max(0, state.layout.cols); x++) {
    for (let y = 0; y < Math.max(0, state.layout.rows); y++) {
      if (!occupied.has(`${x},${y}`)) return { x, y };
    }
  }
  return null;
}

export function moveItem(
  state: DesktopState,
  itemId: string,
  rawPos: GridPos,
  opts: MoveOptions = {}
): DesktopState {
  const next = structuredClone(state) as DesktopState;
  const targetPos = next.layout.snap ? clampPos(rawPos, next.layout) : rawPos;
  const moving = next.items.find((i) => i.id === itemId);
  if (!moving) return state;

  const occupant = next.items.find(
    (i) =>
      i.id !== itemId &&
      i.folder === moving.folder &&
      i.pos.x === targetPos.x &&
      i.pos.y === targetPos.y
  );

  if (occupant && opts.mergeIntoFolder) {
    if (moving.kind === "folder" || occupant.kind === "folder") {
      return state;
    }

    const destinationFolder = occupant.folder;
    const folderId = `folder:${occupant.id}:${moving.id}`;
    const folderItem: DesktopItem = {
      id: folderId,
      label: opts.folderName ?? "New Folder",
      kind: "folder",
      source: "folder",
      folder: destinationFolder,
      pos: { ...occupant.pos },
      children: [occupant.id, moving.id],
    };
    occupant.folder = folderId;
    occupant.pos = { ...occupant.pos };
    moving.folder = folderId;
    moving.pos = { ...occupant.pos };
    next.items.push(folderItem);
    return syncFolderMirrors(next);
  }

  if (occupant) {
    const movingFolder = moving.folder;
    const occupantFolder = occupant.folder;
    occupant.pos = { ...moving.pos };
    occupant.folder = movingFolder;
    moving.folder = occupantFolder;
  }
  moving.pos = targetPos;
  return syncFolderMirrors(next);
}

export function ingestDrop(state: DesktopState, payload: DropPayload): DesktopState {
  const next = structuredClone(state) as DesktopState;
  const folder = payload.folder ?? "Desktop";
  const existing = next.items.find((i) => i.id === payload.id);

  if (existing) {
    const previousFolder = existing.folder;
    existing.label = payload.label;
    existing.target = payload.target;
    if (payload.preferredPos) {
      existing.folder = folder;
      return moveItem(next, existing.id, payload.preferredPos);
    }
    if (previousFolder !== folder) {
      const pos = findNextFreeSlot(next, folder);
      if (!pos) return state;
      existing.pos = pos;
    }
    existing.folder = folder;
    return syncFolderMirrors(next);
  }

  const preferred = payload.preferredPos
    ? clampPos(payload.preferredPos, next.layout)
    : undefined;
  const preferredOccupied = preferred
    ? next.items.some(
        (item) =>
          item.folder === folder &&
          item.pos.x === preferred.x &&
          item.pos.y === preferred.y
      )
    : false;
  const pos =
    preferred && !preferredOccupied
      ? preferred
      : findNextFreeSlot(next, folder);
  if (!pos) return state;

  next.items.push({
    id: payload.id,
    label: payload.label,
    kind: payload.kind,
    source: payload.source,
    folder,
    pos,
    target: payload.target,
  });

  return syncFolderMirrors(next);
}

export function syncFolderMirrors(state: DesktopState): DesktopState {
  const folders: Record<string, string[]> = Object.assign(Object.create(null), {
    Desktop: [],
    Tools: [],
  });

  for (const item of state.items) {
    if (item.kind === "folder") {
      folders[item.label] = item.children ? [...item.children] : [];
      continue;
    }
    let bucket = item.folder;
    if (bucket !== "Desktop" && bucket !== "Tools") {
      const parentFolder = state.items.find(
        (candidate) => candidate.kind === "folder" && candidate.id === bucket
      );
      bucket = parentFolder?.label ?? "Desktop";
    }
    folders[bucket] ??= [];
    if (!folders[bucket].includes(item.label)) {
      folders[bucket].push(item.label);
    }
  }

  state.folders = folders;
  return state;
}