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
  const next = moveItem(state, "terminal", { x: 1, y: 0 });
  const term = next.items.find((i) => i.id === "terminal");
  const files = next.items.find((i) => i.id === "files");
  assert.deepEqual(term?.pos, { x: 1, y: 0 });
  assert.deepEqual(files?.pos, { x: 0, y: 0 });
});

test("moveItem merges two items into a folder when requested", () => {
  const state = makeInitialState();
  const next = moveItem(state, "files", { x: 0, y: 0 }, {
    mergeIntoFolder: true,
    folderName: "Dev",
  });
  const folder = next.items.find((i) => i.kind === "folder");
  assert.ok(folder);
  assert.deepEqual(folder?.children, ["terminal", "files"]);
  assert.equal(next.items.find((i) => i.id === "files")?.folder, folder?.id);
});

test("ingestDrop finds the next free slot and stays idempotent on re-drop", () => {
  const state = makeInitialState();
  assert.deepEqual(findNextFreeSlot(state, "Desktop"), { x: 0, y: 1 });

  const payload = normalizeAppInput({
    label: "Notes",
    source: "arc",
    target: "org.example.notes",
  });

  const once = ingestDrop(state, payload);
  const twice = ingestDrop(once, payload);
  assert.equal(twice.items.filter((i) => i.id === payload.id).length, 1);
});

test("activateItem resolves Terminal target", () => {
  const state = makeInitialState();
  const result = activateItem(state, "terminal");
  assert.equal(result.ok, true);
  assert.equal(result.action, "launch");
  assert.equal(result.target, "chrome://terminal");
});