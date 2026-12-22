import test from "node:test";
import assert from "node:assert/strict";
import type { DesktopState } from "./desktop.types";
import {
  clampPos,
  findNextFreeSlot,
  ingestDrop,
  moveItem,
  syncFolderMirrors,
} from "./desktopState";
import {
  activateItem,
  DEFAULT_TERMINAL_ITEM,
  normalizeAppInput,
} from "./appRegistry";
import { DesktopDragController } from "./dragController";
import { parseFoldersManifest } from "./storageAdapter";

function makeInitialState(): DesktopState {
  return syncFolderMirrors({
    layout: { cols: 4, rows: 3, snap: true },
    folders: { Desktop: [], Tools: [] },
    items: [
      { ...DEFAULT_TERMINAL_ITEM, pos: { x: 0, y: 0 } },
      {
        id: "files",
        label: "Files",
        kind: "app",
        source: "chromeos",
        folder: "Desktop",
        pos: { x: 1, y: 0 },
        target: "chrome://file-manager",
      },
      {
        id: "browser",
        label: "Browser",
        kind: "app",
        source: "chromeos",
        folder: "Desktop",
        pos: { x: 2, y: 0 },
        target: "chrome://newtab",
      },
    ],
  });
}

test("clampPos stays inside grid bounds and rounds coordinates", () => {
  const layout = { cols: 4, rows: 3, snap: true };
  assert.deepEqual(clampPos({ x: -2, y: 99 }, layout), { x: 0, y: 2 });
  assert.deepEqual(clampPos({ x: 1.6, y: 1.2 }, layout), { x: 2, y: 1 });
});

test("moveItem snaps to empty cell and mirrors folder buckets", () => {
  const state = makeInitialState();
  const next = moveItem(state, "files", { x: 3, y: 2 });
  const files = next.items.find((i) => i.id === "files");
  assert.deepEqual(files?.pos, { x: 3, y: 2 });
  assert.ok(next.folders.Desktop.includes("Files"));
});

test("moveItem swaps positions when dropping onto an occupant", () => {
  const state = makeInitialState();
  const next = moveItem(state, "files", { x: 2, y: 0 });
  const files = next.items.find((i) => i.id === "files");
  const browser = next.items.find((i) => i.id === "browser");
  assert.deepEqual(files?.pos, { x: 2, y: 0 });
  assert.deepEqual(browser?.pos, { x: 1, y: 0 });
});

test("moveItem merges two items into a folder when requested", () => {
  const state = makeInitialState();
  const next = moveItem(state, "files", { x: 2, y: 0 }, {
    mergeIntoFolder: true,
    folderName: "Dev",
  });
  const folder = next.items.find((i) => i.kind === "folder");
  assert.ok(folder);
  assert.deepEqual(folder?.children, ["browser", "files"]);
  assert.equal(next.items.find((i) => i.id === "files")?.folder, folder?.id);
});

test("ingestDrop finds the next free slot and stays idempotent on re-drop", () => {
  const state = makeInitialState();
  assert.deepEqual(findNextFreeSlot(state, "Desktop"), { x: 0, y: 0 });

  const payload = normalizeAppInput({
    label: "Notes",
    source: "arc",
    target: "org.example.notes",
  });

  const once = ingestDrop(state, payload);
  const twice = ingestDrop(once, payload);
  assert.equal(twice.items.filter((i) => i.id === payload.id).length, 1);
});

test("grid slots and swaps are scoped to their containing folder", () => {
  const state = makeInitialState();
  assert.deepEqual(findNextFreeSlot(state, "Tools"), { x: 0, y: 1 });

  const next = moveItem(state, "files", { x: 0, y: 0 });
  assert.deepEqual(next.items.find((item) => item.id === "files")?.pos, { x: 0, y: 0 });
  assert.deepEqual(next.items.find((item) => item.id === "terminal")?.pos, { x: 0, y: 0 });
});

test("a full folder returns no free slot instead of overlapping an item", () => {
  const state = makeInitialState();
  state.layout = { cols: 2, rows: 1, snap: true };
  state.items.find((item) => item.id === "files")!.pos = { x: 0, y: 0 };
  state.items.find((item) => item.id === "browser")!.pos = { x: 1, y: 0 };
  assert.equal(findNextFreeSlot(state, "Desktop"), null);
});

test("external drops use a free slot when the requested cell is occupied", () => {
  const state = makeInitialState();
  const dropped = ingestDrop(state, {
    id: "drop:notes",
    label: "Notes",
    kind: "url",
    source: "stub",
    target: "https://example.test/",
    folder: "Desktop",
    preferredPos: { x: 2, y: 0 },
  });

  assert.deepEqual(dropped.items.find((item) => item.id === "drop:notes")?.pos, { x: 0, y: 0 });
});

test("external drops into a full grid do not create overlapping items", () => {
  const state = makeInitialState();
  state.layout = { cols: 2, rows: 1, snap: true };
  state.items.find((item) => item.id === "files")!.pos = { x: 0, y: 0 };
  state.items.find((item) => item.id === "browser")!.pos = { x: 1, y: 0 };
  const dropped = ingestDrop(state, {
    id: "drop:notes",
    label: "Notes",
    kind: "url",
    source: "stub",
    target: "https://example.test/",
    folder: "Desktop",
    preferredPos: { x: 1, y: 0 },
  });

  assert.equal(dropped, state);
});

test("pointerToGrid assigns cell and gap points to the nearest tile", () => {
  const state = makeInitialState();
  const controller = new DesktopDragController(
    () => state,
    {
      originX: 10,
      originY: 20,
      cellWidth: 96,
      cellHeight: 96,
      gapX: 12,
      gapY: 12,
    },
    { onStateChange: () => undefined }
  );

  assert.deepEqual(controller.pointerToGrid(90, 40), { x: 0, y: 0 });
  assert.deepEqual(controller.pointerToGrid(113, 40), { x: 1, y: 0 });
});

test("pointer release applies the final position and completes dwell merges", () => {
  const state = makeInitialState();
  let nextState = state;
  const controller = new DesktopDragController(
    () => nextState,
    {
      originX: 0,
      originY: 0,
      cellWidth: 96,
      cellHeight: 96,
      gapX: 12,
      gapY: 12,
      dragThresholdPx: 6,
      hoverMergeDwellMs: 550,
    },
    { onStateChange: (next) => (nextState = next) }
  );

  controller.onPointerDown(1, "files", 130, 40);
  controller.onPointerMove(1, 264, 40, 1000);
  controller.onPointerUp(1, false, 264, 40, 1600);

  const folder = nextState.items.find((item) => item.kind === "folder");
  assert.ok(folder);
  assert.deepEqual(folder?.children, ["browser", "files"]);
});

test("merge hover becomes visible after the dwell delay without pointer movement", async () => {
  const state = makeInitialState();
  const controller = new DesktopDragController(
    () => state,
    {
      originX: 0,
      originY: 0,
      cellWidth: 96,
      cellHeight: 96,
      gapX: 12,
      gapY: 12,
      dragThresholdPx: 6,
      hoverMergeDwellMs: 10,
    },
    { onStateChange: () => undefined }
  );
  controller.onPointerDown(1, "files", 130, 40);
  controller.onPointerMove(1, 264, 40, 1000);
  await new Promise((resolve) => setTimeout(resolve, 25));

  assert.equal(controller.getSession()?.mergeCandidate, true);
  controller.cancelDrag();
});

test("activateItem resolves Terminal target", () => {
  const state = makeInitialState();
  const result = activateItem(state, "terminal");
  assert.equal(result.ok, true);
  assert.equal(result.action, "launch");
  assert.equal(result.target, "chrome://terminal");
});

test("malformed manifests fail instead of silently resetting user layout", () => {
  assert.throws(() => parseFoldersManifest("{"), /not valid JSON/);
  assert.throws(() => parseFoldersManifest("[]"), /must contain a JSON object/);
});

test("a valid empty v2 manifest remains empty", () => {
  const state = parseFoldersManifest(JSON.stringify({
    version: 2,
    layout: { cols: 4, rows: 3, snap: true },
    folders: { Desktop: [], Tools: [] },
    pinned: [],
    items: [],
  }));
  assert.deepEqual(state.items, []);
});