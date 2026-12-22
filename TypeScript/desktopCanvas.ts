import type { DesktopItem, DesktopState, GridPos } from "./desktop.types";
import { DesktopDragController, type DragSession, type ViewportMetrics } from "./dragController";
import type { OpenerResult } from "./appRegistry";
import { findNextFreeSlot } from "./desktopState";

export interface DesktopCanvasOptions {
  container: HTMLElement;
  folder?: string;
  cellWidth?: number;
  cellHeight?: number;
  gapX?: number;
  gapY?: number;
  onStateChange: (nextState: DesktopState) => void;
  onActivate?: (result: OpenerResult) => void;
  onFileDrop?: (file: File) => Promise<{ id: string; target: string }>;
  onError?: (error: Error) => void;
}

export class DesktopCanvasRenderer {
  private readonly folder: string;
  private readonly cellWidth: number;
  private readonly cellHeight: number;
  private readonly gapX: number;
  private readonly gapY: number;

  private state: DesktopState;
  private session: DragSession | null = null;
  private readonly controller: DesktopDragController;
  private readonly boardEl: HTMLDivElement;
  private readonly ghostEl: HTMLDivElement;

  constructor(initialState: DesktopState, private readonly options: DesktopCanvasOptions) {
    this.state = initialState;
    this.folder = options.folder ?? "Desktop";
    this.cellWidth = options.cellWidth ?? 96;
    this.cellHeight = options.cellHeight ?? 96;
    this.gapX = options.gapX ?? 12;
    this.gapY = options.gapY ?? 12;

    this.boardEl = document.createElement("div");
    this.boardEl.className = "chosdm-board";
    this.boardEl.style.position = "relative";
    this.boardEl.style.userSelect = "none";
    this.boardEl.style.touchAction = "none";

    this.ghostEl = document.createElement("div");
    this.ghostEl.className = "chosdm-ghost";
    this.ghostEl.style.position = "fixed";
    this.ghostEl.style.pointerEvents = "none";
    this.ghostEl.style.display = "none";
    this.ghostEl.style.zIndex = "9999";

    options.container.innerHTML = "";
    options.container.appendChild(this.boardEl);
    options.container.appendChild(this.ghostEl);

    this.controller = new DesktopDragController(
      () => this.state,
      this.computeMetrics(),
      {
        onStateChange: (nextState) => {
          this.state = nextState;
          this.render();
          options.onStateChange(nextState);
        },
        onSessionChange: (nextSession) => {
          this.session = nextSession;
          this.renderGhost();
          this.highlightTiles();
        },
        onActivate: options.onActivate,
      }
    );

    this.bindBoardEvents();
    this.render();
  }

  public setState(nextState: DesktopState): void {
    this.state = nextState;
    this.controller.updateMetrics(this.computeMetrics());
    this.render();
  }

  public destroy(): void {
    this.ghostEl.remove();
    this.boardEl.remove();
  }

  private computeMetrics(): ViewportMetrics {
    const rect = this.boardEl.getBoundingClientRect();
    return {
      originX: rect.left,
      originY: rect.top,
      cellWidth: this.cellWidth,
      cellHeight: this.cellHeight,
      gapX: this.gapX,
      gapY: this.gapY,
      dragThresholdPx: 6,
      hoverMergeDwellMs: 550,
    };
  }

  private cellToPx(pos: GridPos): { left: number; top: number } {
    return {
      left: pos.x * (this.cellWidth + this.gapX),
      top: pos.y * (this.cellHeight + this.gapY),
    };
  }

  private bindBoardEvents(): void {
    this.boardEl.addEventListener("pointermove", (ev) => {
      this.controller.updateMetrics(this.computeMetrics());
      this.controller.onPointerMove(ev.pointerId, ev.clientX, ev.clientY, performance.now());
    });

    const finishPointer = (ev: PointerEvent) => {
      this.controller.updateMetrics(this.computeMetrics());
      this.controller.onPointerUp(
        ev.pointerId,
        ev.shiftKey,
        ev.clientX,
        ev.clientY,
        performance.now()
      );
    };

    this.boardEl.addEventListener("pointerup", finishPointer);
    this.boardEl.addEventListener("pointercancel", (ev) => {
      if (this.session?.pointerId === ev.pointerId) {
        this.controller.cancelDrag();
      }
    });
    this.boardEl.addEventListener("lostpointercapture", (ev) => {
      if (this.session?.pointerId === ev.pointerId) {
        this.controller.cancelDrag();
      }
    });

    this.boardEl.addEventListener("dragover", (ev) => {
      ev.preventDefault();
    });

    this.boardEl.addEventListener("drop", (ev) => {
      ev.preventDefault();
      this.controller.updateMetrics(this.computeMetrics());
      const transfer = ev.dataTransfer;
      if (!transfer) return;

      const file = transfer.files?.[0];
      if (file) {
        if (!this.options.onFileDrop) {
          this.options.onError?.(
            new Error("File drops require a persistent file-storage handler")
          );
          return;
        }
        if (!findNextFreeSlot(this.state, this.folder)) {
          this.options.onError?.(new Error("No free desktop slot for the dropped file"));
          return;
        }
        void this.options.onFileDrop(file)
          .then(({ id, target }) => {
            this.controller.handleExternalDrop(
              {
                id,
                label: file.name,
                kind: "file",
                source: "stub",
                target,
                folder: this.folder,
              },
              ev.clientX,
              ev.clientY
            );
          })
          .catch((cause: unknown) => {
            this.options.onError?.(
              cause instanceof Error ? cause : new Error(String(cause))
            );
          });
        return;
      }

      const uri = transfer
        .getData("text/uri-list")
        .split(/\r?\n/)
        .map((line) => line.trim())
        .find((line) => line && !line.startsWith("#"));
      const text = transfer.getData("text/plain").trim();
      const target = uri || (isSupportedDropUrl(text) ? text : "");
      if (!target) return;

      const label = getDropLabel(target) || "Dropped Item";
      const identity = target;

      this.controller.handleExternalDrop(
        {
          id: `drop:${identity.toLowerCase().replace(/[^a-z0-9]+/g, "-")}`,
          label,
          kind: "url",
          source: "stub",
          target,
          folder: this.folder,
        },
        ev.clientX,
        ev.clientY
      );
    });
  }

  private render(): void {
    const { cols, rows } = this.state.layout;
    this.boardEl.style.width = `${cols * (this.cellWidth + this.gapX) - this.gapX}px`;
    this.boardEl.style.height = `${rows * (this.cellHeight + this.gapY) - this.gapY}px`;
    this.boardEl.innerHTML = "";

    const visibleItems = this.state.items.filter((item) => item.folder === this.folder);
    for (const item of visibleItems) {
      const tile = this.createTile(item);
      this.boardEl.appendChild(tile);
    }
    this.highlightTiles();
  }

  private createTile(item: DesktopItem): HTMLButtonElement {
    const { left, top } = this.cellToPx(item.pos);
    const btn = document.createElement("button");
    btn.type = "button";
    btn.dataset.itemId = item.id;
    btn.className = `chosdm-tile chosdm-kind-${item.kind}`;
    btn.style.position = "absolute";
    btn.style.left = `${left}px`;
    btn.style.top = `${top}px`;
    btn.style.width = `${this.cellWidth}px`;
    btn.style.height = `${this.cellHeight}px`;
    btn.style.display = "flex";
    btn.style.flexDirection = "column";
    btn.style.alignItems = "center";
    btn.style.justifyContent = "center";
    btn.style.gap = "6px";
    btn.draggable = false;

    const badge = document.createElement("span");
    badge.className = "chosdm-badge";
    badge.textContent = item.kind === "folder" ? "DIR" : item.source.toUpperCase();

    const label = document.createElement("span");
    label.className = "chosdm-label";
    label.textContent = item.label;

    btn.append(badge, label);

    btn.addEventListener("pointerdown", (ev) => {
      if (ev.button !== 0) return;
      this.controller.updateMetrics(this.computeMetrics());
      this.boardEl.setPointerCapture?.(ev.pointerId);
      this.controller.onPointerDown(ev.pointerId, item.id, ev.clientX, ev.clientY);
    });
    btn.addEventListener("click", (ev) => {
      if (ev.detail === 0) {
        this.controller.activate(item.id);
      }
    });

    return btn;
  }

  private highlightTiles(): void {
    const tiles = this.boardEl.querySelectorAll<HTMLButtonElement>(".chosdm-tile");
    tiles.forEach((tile) => {
      const id = tile.dataset.itemId;
      const isDragging = this.session?.active && this.session.itemId === id;
      const isMergeTarget = this.session?.active && this.session.hoverTargetId === id;

      tile.style.opacity = isDragging ? "0.35" : "1";
      tile.style.outline = isMergeTarget
        ? this.session?.mergeCandidate
          ? "3px solid #22c55e"
          : "2px dashed #38bdf8"
        : "none";
    });
  }

  private renderGhost(): void {
    if (!this.session || !this.session.active) {
      this.ghostEl.style.display = "none";
      return;
    }

    const item = this.state.items.find((entry) => entry.id === this.session?.itemId);
    if (!item) {
      this.ghostEl.style.display = "none";
      return;
    }

    this.ghostEl.style.display = "flex";
    this.ghostEl.style.width = `${this.cellWidth}px`;
    this.ghostEl.style.height = `${this.cellHeight}px`;
    this.ghostEl.style.left = `${this.session.currentX - this.cellWidth / 2}px`;
    this.ghostEl.style.top = `${this.session.currentY - this.cellHeight / 2}px`;
    this.ghostEl.textContent = this.session.mergeCandidate ? `+ ${item.label}` : item.label;
  }
}

function isSupportedDropUrl(value: string): boolean {
  try {
    const protocol = new URL(value).protocol;
    return ["http:", "https:", "chrome:", "file:", "mailto:"].includes(protocol);
  } catch {
    return false;
  }
}

function getDropLabel(value: string): string {
  try {
    const url = new URL(value);
    const name = url.pathname.split("/").filter(Boolean).pop() || url.hostname || value;
    return decodeURIComponent(name);
  } catch {
    return value;
  }
}