export type AppSource = "chromeos" | "arc" | "crostini" | "stub" | "folder";
export type ItemKind = "app" | "file" | "url" | "folder";

export interface GridPos {
  x: number; // 0 .. cols - 1
  y: number; // 0 .. rows - 1
}

export interface DesktopItem {
  id: string;
  label: string;
  kind: ItemKind;
  source: AppSource;
  folder: string;          // "Desktop" | "Tools" | custom folder id
  pos: GridPos;
  target?: string;         // e.g. app id, uri, or file path
  children?: string[];     // item ids when kind === "folder"
}

export interface LayoutConfig {
  cols: number;
  rows: number;
  snap: boolean;
}

export interface DesktopState {
  layout: LayoutConfig;
  folders: Record<string, string[]>; // mirrors legacy folders.json compatibility
  items: DesktopItem[];
}

export interface DropPayload {
  id: string;
  label: string;
  kind: Exclude<ItemKind, "folder">;
  source: Exclude<AppSource, "folder">;
  target: string;
  preferredPos?: GridPos;
  folder?: string;
}