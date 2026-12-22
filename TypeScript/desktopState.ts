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
  return {
    x: Math.max(0, Math.min(layout.cols - 1, Math.round(pos.x))),
    y: Math.max(0, Math.min(layout.rows - 1, Math.round(pos.y))),
  };
}

export function findNextFreeSlot(state: DesktopState, _folder = "Desktop"): GridPos {
  const occupied = new Set(
    state.items
      .map((i) => `${i.pos.x},${i.pos.y}`)
  );

  for (let x = 0; x < state.layout.cols; x++) {
    for (let y = 0; y < state.layout.rows; y++) {
      if (!occupied.has(`${x},${y}`)) return { x, y };
    }
  }
  return { x: state.layout.cols - 1, y: state.layout.rows - 1 };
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
    (i) => i.id !== itemId && i.pos.x === targetPos.x && i.pos.y === targetPos.y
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
    existing.label = payload.label;
    existing.target = payload.target;
    existing.folder = folder;
    if (payload.preferredPos) {
      return moveItem(next, existing.id, payload.preferredPos);
    }
    return syncFolderMirrors(next);
  }

  const pos = payload.preferredPos
    ? clampPos(payload.preferredPos, next.layout)
    : findNextFreeSlot(next, folder);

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
  const folders: Record<string, string[]> = { Desktop: [], Tools: [] };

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