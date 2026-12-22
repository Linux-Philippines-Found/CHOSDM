import type { DesktopItem, DesktopState, GridPos } from "./desktop.types";
import { clampPos, ingestDrop, moveItem, type DropPayload } from "./desktopState";
import { activateItem, type OpenerResult } from "./appRegistry";

export interface ViewportMetrics {
  originX: number;
  originY: number;
  cellWidth: number;
  cellHeight: number;
  gapX?: number;
  gapY?: number;
  dragThresholdPx?: number;
  hoverMergeDwellMs?: number;
}

export interface DragSession {
  pointerId: number;
  itemId: string;
  folder: string;
  startX: number;
  startY: number;
  currentX: number;
  currentY: number;
  active: boolean;
  hoverCell: GridPos;
  hoverTargetId?: string;
  mergeCandidate: boolean;
  hoverSinceMs?: number;
}

export interface DragCallbacks {
  onStateChange: (nextState: DesktopState) => void;
  onSessionChange?: (session: DragSession | null) => void;
  onActivate?: (result: OpenerResult) => void;
}

export class DesktopDragController {
  private session: DragSession | null = null;
  private mergeTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(
    private getState: () => DesktopState,
    private metrics: ViewportMetrics,
    private callbacks: DragCallbacks
  ) {}

  public getSession(): DragSession | null {
    return this.session ? { ...this.session, hoverCell: { ...this.session.hoverCell } } : null;
  }

  public updateMetrics(partial: Partial<ViewportMetrics>): void {
    this.metrics = { ...this.metrics, ...partial };
  }

  public pointerToGrid(clientX: number, clientY: number): GridPos {
    const state = this.getState();
    const gapX = this.metrics.gapX ?? 0;
    const gapY = this.metrics.gapY ?? 0;
    const stepX = Math.max(1, this.metrics.cellWidth + gapX);
    const stepY = Math.max(1, this.metrics.cellHeight + gapY);

    const rawX = Math.floor((clientX - this.metrics.originX + gapX / 2) / stepX);
    const rawY = Math.floor((clientY - this.metrics.originY + gapY / 2) / stepY);
    return clampPos({ x: rawX, y: rawY }, state.layout);
  }

  public onPointerDown(pointerId: number, itemId: string, clientX: number, clientY: number): void {
    if (this.session) return;
    this.clearMergeTimer();
    const state = this.getState();
    const item = state.items.find((entry) => entry.id === itemId);
    if (!item) return;

    this.session = {
      pointerId,
      itemId,
      folder: item.folder,
      startX: clientX,
      startY: clientY,
      currentX: clientX,
      currentY: clientY,
      active: false,
      hoverCell: { ...item.pos },
      mergeCandidate: false,
    };
    this.callbacks.onSessionChange?.(this.getSession());
  }

  public onPointerMove(pointerId: number, clientX: number, clientY: number, nowMs = Date.now()): void {
    if (!this.session || this.session.pointerId !== pointerId) return;

    const threshold = this.metrics.dragThresholdPx ?? 6;
    const dist = Math.hypot(clientX - this.session.startX, clientY - this.session.startY);
    if (!this.session.active && dist < threshold) {
      return;
    }

    const state = this.getState();
    const hoverCell = this.pointerToGrid(clientX, clientY);
    const occupant: DesktopItem | undefined = state.items.find(
      (entry) =>
        entry.id !== this.session!.itemId &&
        entry.folder === this.session!.folder &&
        entry.pos.x === hoverCell.x &&
        entry.pos.y === hoverCell.y
    );

    const prevTarget = this.session.hoverTargetId;
    const nextTarget = occupant?.id;
    let hoverSinceMs = this.session.hoverSinceMs;

    if (!nextTarget) {
      hoverSinceMs = undefined;
    } else if (prevTarget !== nextTarget) {
      hoverSinceMs = nowMs;
      this.clearMergeTimer();
      const dwellMs = this.metrics.hoverMergeDwellMs ?? 550;
      this.mergeTimer = setTimeout(() => {
        if (
          this.session?.pointerId === pointerId &&
          this.session.hoverTargetId === nextTarget
        ) {
          this.session = { ...this.session, mergeCandidate: true };
          this.callbacks.onSessionChange?.(this.getSession());
        }
      }, Math.max(0, dwellMs));
    }
    if (!nextTarget) this.clearMergeTimer();

    const dwellMs = this.metrics.hoverMergeDwellMs ?? 550;
    const mergeCandidate =
      Boolean(nextTarget) &&
      typeof hoverSinceMs === "number" &&
      nowMs - hoverSinceMs >= dwellMs;

    this.session = {
      ...this.session,
      currentX: clientX,
      currentY: clientY,
      active: true,
      hoverCell,
      hoverTargetId: nextTarget,
      mergeCandidate,
      hoverSinceMs,
    };

    this.callbacks.onSessionChange?.(this.getSession());
  }

  public onPointerUp(
    pointerId: number,
    forceMerge = false,
    clientX?: number,
    clientY?: number,
    nowMs = Date.now()
  ): void {
    if (!this.session || this.session.pointerId !== pointerId) return;

    if (typeof clientX === "number" && typeof clientY === "number") {
      this.onPointerMove(pointerId, clientX, clientY, nowMs);
    }

    const current = this.session;
    if (!current) return;
    this.clearMergeTimer();
    this.session = null;
    this.callbacks.onSessionChange?.(null);

    const state = this.getState();
    if (!current.active) {
      const result = activateItem(state, current.itemId);
      this.callbacks.onActivate?.(result);
      return;
    }

    const dwellMs = this.metrics.hoverMergeDwellMs ?? 550;
    const mergeReady =
      current.mergeCandidate ||
      (typeof current.hoverSinceMs === "number" && nowMs - current.hoverSinceMs >= dwellMs);
    const mergeIntoFolder = Boolean(current.hoverTargetId && (forceMerge || mergeReady));
    const nextState = moveItem(state, current.itemId, current.hoverCell, {
      mergeIntoFolder,
    });
    if (nextState !== state) {
      this.callbacks.onStateChange(nextState);
    }
  }

  public activate(itemId: string): void {
    const result = activateItem(this.getState(), itemId);
    this.callbacks.onActivate?.(result);
  }

  public cancelDrag(): void {
    if (!this.session) return;
    this.clearMergeTimer();
    this.session = null;
    this.callbacks.onSessionChange?.(null);
  }

  private clearMergeTimer(): void {
    if (this.mergeTimer !== null) {
      clearTimeout(this.mergeTimer);
      this.mergeTimer = null;
    }
  }

  public handleExternalDrop(payload: DropPayload, clientX?: number, clientY?: number): void {
    const state = this.getState();
    const preferredPos =
      typeof clientX === "number" && typeof clientY === "number"
        ? this.pointerToGrid(clientX, clientY)
        : payload.preferredPos;

    const nextState = ingestDrop(state, {
      ...payload,
      preferredPos,
    });
    if (nextState !== state) {
      this.callbacks.onStateChange(nextState);
    }
  }
}