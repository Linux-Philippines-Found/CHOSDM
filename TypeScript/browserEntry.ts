import type { OpenerResult } from "./appRegistry";
import { BrowserFileStore, BrowserStorageIO } from "./browserStorage";
import { DesktopWorkspace } from "./desktopWorkspace";
import { createDefaultDesktopState, serializeFoldersManifest } from "./storageAdapter";

const manifestKey = "chosdm.desktop.manifest.v2";

function requireElement(id: string): HTMLElement {
  const element = document.querySelector<HTMLElement>(id);
  if (!element) {
    throw new Error(`CHOSDM web preview is missing required element ${id}`);
  }
  return element;
}

const desktop = requireElement("#desktop");
const drawer = requireElement("#folder-drawer");
const status = requireElement("#status");

const showStatus = (message: string): void => {
  status.textContent = message;
};

async function startPreview(): Promise<void> {
  let io: BrowserStorageIO;
  try {
    io = new BrowserStorageIO(window.localStorage);
    if (window.localStorage.getItem(manifestKey) === null) {
      const seed = serializeFoldersManifest(createDefaultDesktopState());
      await io.writeTextAtomic(manifestKey, `${JSON.stringify(seed, null, 2)}\n`);
    }
  } catch (cause) {
    showStatus(
      `Browser storage unavailable. Open the preview over localhost: ${
        cause instanceof Error ? cause.message : String(cause)
      }`
    );
    return;
  }

  let fileStore: BrowserFileStore | undefined;
  try {
    fileStore = new BrowserFileStore();
  } catch (error) {
    console.error(error);
  }

  await DesktopWorkspace.mount({
    container: desktop,
    folderContainer: drawer,
    manifestPath: manifestKey,
    io,
    onLaunch: (result: OpenerResult) => {
      if (!result.target) {
        showStatus(`No launch target for ${result.itemId}`);
        return;
      }

      if (result.target.startsWith("chosdm-file://")) {
        if (!fileStore) {
          showStatus("Persistent file storage is unavailable in this browser");
          return;
        }
        const fileId = result.target.slice("chosdm-file://".length);
        const opened = window.open("about:blank", "_blank");
        if (!opened) {
          showStatus("The browser blocked opening the dropped file");
          return;
        }
        opened.opener = null;
        void fileStore.load(fileId).then((file) => {
          const fileUrl = URL.createObjectURL(file.blob);
          opened.location.replace(fileUrl);
          window.setTimeout(() => URL.revokeObjectURL(fileUrl), 120_000);
          showStatus(`Opened ${file.name}`);
        }).catch((error: unknown) => {
          opened.close();
          showStatus(
            `Could not open dropped file: ${
              error instanceof Error ? error.message : String(error)
            }`
          );
        });
        return;
      }

      let target: URL;
      try {
        target = new URL(result.target);
      } catch {
        showStatus(`Unsupported launch target for ${result.itemId}`);
        return;
      }
      if (!["http:", "https:", "chrome:", "file:", "mailto:"].includes(target.protocol)) {
        showStatus(`Blocked unsupported launch scheme: ${target.protocol}`);
        return;
      }

      const opened = window.open(result.target, "_blank");
      if (opened) opened.opener = null;
      showStatus(
        opened
          ? `Opened ${result.target}`
          : `The browser blocked ${result.target}; allow the page to open the target`
      );
    },
    onFileDrop: (file) => {
      if (!fileStore) {
        return Promise.reject(new Error("Persistent browser file storage is unavailable"));
      }
      return fileStore.save(file);
    },
    onError: (error) => {
      showStatus(`CHOSDM error: ${error.message}`);
      console.error(error);
    },
  });

  showStatus(
    fileStore
      ? "Ready. Drag icons to rearrange; drop a URL or file onto the board."
      : "Ready. Layout persists; file drops are unavailable because IndexedDB could not be opened."
  );
}

void startPreview().catch((error: unknown) => {
  showStatus(
    `Could not load desktop: ${error instanceof Error ? error.message : String(error)}`
  );
  console.error(error);
});
