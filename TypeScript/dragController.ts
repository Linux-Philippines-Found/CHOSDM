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

    const rawX = (clientX - this.metrics.originX) / stepX;
    const rawY = (clientY - this.metrics.originY) / stepY;
    return clampPos({ x: rawX, y: rawY }, state.layout);
  }

  public onPointerDown(pointerId: number, itemId: string, clientX: number, clientY: number): void {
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
    }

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

  public onPointerUp(pointerId: number, forceMerge = false): void {
    if (!this.session || this.session.pointerId !== pointerId) return;

    const current = this.session;
    this.session = null;
    this.callbacks.onSessionChange?.(null);

    const state = this.getState();
    if (!current.active) {
      const result = activateItem(state, current.itemId);
      this.callbacks.onActivate?.(result);
      return;
    }

    const mergeIntoFolder = Boolean(current.hoverTargetId && (forceMerge || current.mergeCandidate));
    const nextState = moveItem(state, current.itemId, current.hoverCell, {
      mergeIntoFolder,
    });
    this.callbacks.onStateChange(nextState);
  }

  public cancelDrag(): void {
    if (!this.session) return;
    this.session = null;
    this.callbacks.onSessionChange?.(null);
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
    this.callbacks.onStateChange(nextState);
  }
}