import type { DesktopItem, DesktopState } from "./desktop.types";
import { findNextFreeSlot, syncFolderMirrors } from "./desktopState";

export interface FolderDrawerOptions {
  container: HTMLElement;
  onStateChange: (nextState: DesktopState) => void;
  onActivateItem?: (itemId: string) => void;
}

export class FolderDrawer {
  private openFolderId: string | null = null;
  private readonly rootEl: HTMLDivElement;

  constructor(
    private getState: () => DesktopState,
    private readonly options: FolderDrawerOptions
  ) {
    this.rootEl = document.createElement("div");
    this.rootEl.className = "chosdm-drawer";
    this.rootEl.style.display = "none";
    this.rootEl.style.marginTop = "16px";
    this.rootEl.style.padding = "12px";
    this.rootEl.style.border = "1px solid #334155";
    this.rootEl.style.borderRadius = "8px";
    options.container.appendChild(this.rootEl);
  }

  public open(folderId: string): void {
    const folder = this.getState().items.find(
      (i) => i.id === folderId && i.kind === "folder"
    );
    if (!folder) return;
    this.openFolderId = folderId;
    this.render();
  }

  public close(): void {
    this.openFolderId = null;
    this.rootEl.style.display = "none";
    this.rootEl.innerHTML = "";
  }

  public refresh(): void {
    if (this.openFolderId) {
      this.render();
    }
  }

  public destroy(): void {
    this.rootEl.remove();
  }

  private render(): void {
    const state = this.getState();
    const folder = state.items.find(
      (i) => i.id === this.openFolderId && i.kind === "folder"
    );
    if (!folder) {
      this.close();
      return;
    }

    this.rootEl.style.display = "block";
    this.rootEl.innerHTML = "";

    const header = document.createElement("div");
    header.style.display = "flex";
    header.style.gap = "8px";
    header.style.alignItems = "center";
    header.style.marginBottom = "10px";

    const nameInput = document.createElement("input");
    nameInput.type = "text";
    nameInput.value = folder.label;
    nameInput.setAttribute("aria-label", "Folder name");

    const renameBtn = document.createElement("button");
    renameBtn.type = "button";
    renameBtn.textContent = "Rename";
    renameBtn.addEventListener("click", () => {
      const trimmed = nameInput.value.trim();
      if (!trimmed) return;
      const next = structuredClone(this.getState()) as DesktopState;
      const targetFolder = next.items.find((i) => i.id === folder.id);
      if (!targetFolder) return;
      targetFolder.label = trimmed;
      this.options.onStateChange(syncFolderMirrors(next));
      this.render();
    });

    const closeBtn = document.createElement("button");
    closeBtn.type = "button";
    closeBtn.textContent = "Close";
    closeBtn.addEventListener("click", () => this.close());

    header.append(nameInput, renameBtn, closeBtn);
    this.rootEl.appendChild(header);

    const childIds = folder.children ?? [];
    const grid = document.createElement("div");
    grid.style.display = "flex";
    grid.style.flexWrap = "wrap";
    grid.style.gap = "8px";

    for (const childId of childIds) {
      const child = state.items.find((i) => i.id === childId);
      if (!child) continue;

      const card = document.createElement("div");
      card.style.display = "flex";
      card.style.gap = "6px";
      card.style.alignItems = "center";
      card.style.padding = "6px 10px";
      card.style.border = "1px solid #475569";
      card.style.borderRadius = "6px";

      const openBtn = document.createElement("button");
      openBtn.type = "button";
      openBtn.textContent = `${child.label} (${child.source})`;
      openBtn.addEventListener("click", () => {
        this.options.onActivateItem?.(child.id);
      });

      const extractBtn = document.createElement("button");
      extractBtn.type = "button";
      extractBtn.textContent = "Move to Desktop";
      extractBtn.addEventListener("click", () => {
        this.extractItem(folder.id, child.id);
      });

      card.append(openBtn, extractBtn);
      grid.appendChild(card);
    }

    this.rootEl.appendChild(grid);
  }

  private extractItem(folderId: string, itemId: string): void {
    const next = structuredClone(this.getState()) as DesktopState;
    const folder = next.items.find((i) => i.id === folderId && i.kind === "folder");
    const item = next.items.find((i) => i.id === itemId);
    if (!folder || !item) return;

    const destination = folder.folder || "Desktop";
    const destinationPos = findNextFreeSlot(next, destination);
    if (!destinationPos) return;
    folder.children = (folder.children ?? []).filter((id) => id !== itemId);
    item.folder = destination;
    item.pos = destinationPos;

    if (folder.children.length === 0) {
      next.items = next.items.filter((i) => i.id !== folder.id);
      this.openFolderId = null;
    }

    this.options.onStateChange(syncFolderMirrors(next));
    this.render();
  }
}