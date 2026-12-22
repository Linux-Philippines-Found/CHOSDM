import type { DesktopState } from "./desktop.types";
import type { DesktopCanvasOptions } from "./desktopCanvas";
import {
  activateItem,
  type OpenerResult,
} from "./appRegistry";
import { DesktopCanvasRenderer } from "./desktopCanvas";
import { FolderDrawer } from "./folderDrawer";
import {
  DesktopStorageAdapter,
  type StorageIO,
} from "./storageAdapter";

export interface DesktopWorkspaceOptions {
  container: HTMLElement;
  folderContainer?: HTMLElement;
  folder?: string;
  manifestPath: string;
  io: StorageIO;
  onLaunch: (result: OpenerResult) => void;
  onError: (error: Error) => void;
  onFileDrop?: DesktopCanvasOptions["onFileDrop"];
}

export class DesktopWorkspace {
  private readonly storage: DesktopStorageAdapter;
  private readonly renderer: DesktopCanvasRenderer;
  private readonly drawer: FolderDrawer;
  private state: DesktopState;
  private saveQueue: Promise<void> = Promise.resolve();

  private constructor(state: DesktopState, private readonly options: DesktopWorkspaceOptions) {
    this.state = state;
    this.storage = new DesktopStorageAdapter(options.manifestPath, options.io);
    this.renderer = new DesktopCanvasRenderer(state, {
      container: options.container,
      folder: options.folder,
      onStateChange: (nextState) => this.acceptState(nextState),
      onActivate: (result) => this.dispatchActivation(result),
      onFileDrop: options.onFileDrop,
      onError: options.onError,
    });
    this.drawer = new FolderDrawer(() => this.state, {
      container: options.folderContainer ?? options.container,
      onStateChange: (nextState) => this.acceptState(nextState),
      onActivateItem: (itemId) => this.activate(itemId),
    });
  }

  public static async mount(options: DesktopWorkspaceOptions): Promise<DesktopWorkspace> {
    const storage = new DesktopStorageAdapter(options.manifestPath, options.io);
    const state = await storage.load();
    return new DesktopWorkspace(state, options);
  }

  public getState(): DesktopState {
    return structuredClone(this.state) as DesktopState;
  }

  public openFolder(folderId: string): void {
    this.drawer.open(folderId);
  }

  public closeFolder(): void {
    this.drawer.close();
  }

  public async flush(): Promise<void> {
    await this.saveQueue;
  }

  public destroy(): void {
    this.drawer.destroy();
    this.renderer.destroy();
  }

  private activate(itemId: string): void {
    this.dispatchActivation(activateItem(this.state, itemId));
  }

  private dispatchActivation(result: OpenerResult): void {
    if (!result.ok) {
      this.options.onError(new Error(result.reason ?? `Cannot activate ${result.itemId}`));
      return;
    }

    if (result.action === "open_folder") {
      this.drawer.open(result.itemId);
      return;
    }

    if (result.action === "launch") {
      this.options.onLaunch(result);
    }
  }

  private acceptState(nextState: DesktopState): void {
    this.state = nextState;
    this.renderer.setState(nextState);
    this.drawer.refresh();
    const snapshot = structuredClone(nextState) as DesktopState;
    this.saveQueue = this.saveQueue
      .then(() => this.storage.save(snapshot))
      .catch((cause: unknown) => {
        this.options.onError(
          cause instanceof Error ? cause : new Error(String(cause))
        );
      });
  }
}
