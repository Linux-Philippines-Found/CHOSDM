import type { StorageIO } from "./storageAdapter";

export class BrowserStorageIO implements StorageIO {
  constructor(private readonly storage: Storage = window.localStorage) {}

  public async readText(path: string): Promise<string> {
    const value = this.storage.getItem(path);
    if (value === null) {
      throw new Error(`No saved desktop manifest at ${path}`);
    }
    return value;
  }

  public async writeTextAtomic(path: string, content: string): Promise<void> {
    this.storage.setItem(path, content);
  }
}

interface StoredFile {
  name: string;
  type: string;
  blob: Blob;
}

export class BrowserFileStore {
  private readonly database: Promise<IDBDatabase>;

  constructor(
    private readonly databaseName = "chosdm-files",
    private readonly storeName = "files"
  ) {
    if (typeof indexedDB === "undefined") {
      throw new Error("IndexedDB is unavailable; cannot persist dropped files");
    }

    this.database = new Promise((resolve, reject) => {
      const request = indexedDB.open(this.databaseName, 1);
      request.onupgradeneeded = () => {
        const db = request.result;
        if (!db.objectStoreNames.contains(this.storeName)) {
          db.createObjectStore(this.storeName);
        }
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error ?? new Error("Could not open file storage"));
      request.onblocked = () => reject(new Error("File storage upgrade is blocked by another tab"));
    });
  }

  public async save(file: File): Promise<{ id: string; target: string }> {
    const id = crypto.randomUUID();
    const db = await this.database;
    const transaction = db.transaction(this.storeName, "readwrite");
    transaction.objectStore(this.storeName).put(
      { name: file.name, type: file.type, blob: file } satisfies StoredFile,
      id
    );
    await transactionDone(transaction);
    return { id: `drop:file:${id}`, target: `chosdm-file://${id}` };
  }

  public async load(id: string): Promise<StoredFile> {
    const db = await this.database;
    const transaction = db.transaction(this.storeName, "readonly");
    const request = transaction.objectStore(this.storeName).get(id);
    const value = await requestResult<StoredFile | undefined>(request);
    await transactionDone(transaction);
    if (!value) {
      throw new Error(`Dropped file is missing from browser storage: ${id}`);
    }
    return value;
  }
}

function transactionDone(transaction: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error ?? new Error("File storage transaction failed"));
    transaction.onabort = () => reject(transaction.error ?? new Error("File storage transaction was aborted"));
  });
}

function requestResult<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error ?? new Error("File storage request failed"));
  });
}
