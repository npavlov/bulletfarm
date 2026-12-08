/*
 * The tree behind ChangeTree: changed files grouped into compressed folders
 * with their totals, a pinned group first, and the order files are shown in.
 */
import type { DiffScope, DiffStatus } from "./Diff";

/** One changed file in the navigator. */
export interface ChangeTreeFile {
  /** Unique and stable: usually the path. */
  id: string;
  path: string;
  /** The path before a rename. */
  oldPath?: string;
  status: DiffStatus;
  binary?: boolean;
  /** Lines added and removed; absent while unknown or for a binary file. */
  added?: number;
  removed?: number;
  scope?: DiffScope;
  /** The person has marked this version of the file viewed. */
  viewed?: boolean;
  /** Marked viewed once, but the file has changed since. */
  changedSinceViewed?: boolean;
}

export type ChangeTreeGrouping = "folder" | "flat";

/** Files under `prefix` come first, in a group named `label`: a run's spec folder. */
export interface ChangeTreePin {
  label: string;
  prefix: string;
}

export interface FolderNode {
  kind: "folder";
  key: string;
  name: string;
  children: TreeNode[];
  files: number;
  added: number;
  removed: number;
}

export interface FileNode {
  kind: "file";
  key: string;
  name: string;
  file: ChangeTreeFile;
}

export type TreeNode = FolderNode | FileNode;

export interface Row {
  node: TreeNode;
  level: number;
  position: number;
  size: number;
  parent?: string;
}

function pinnedPrefix(pinned: ChangeTreePin | undefined): string {
  if (!pinned?.prefix) return "";
  return pinned.prefix.endsWith("/") ? pinned.prefix : `${pinned.prefix}/`;
}

function folder(key: string, name: string): FolderNode {
  return { kind: "folder", key, name, children: [], files: 0, added: 0, removed: 0 };
}

/** Folders first, then files, each by name. */
function sortNodes(nodes: TreeNode[]): TreeNode[] {
  return nodes.sort((a, b) => (a.kind === b.kind ? a.name.localeCompare(b.name) : a.kind === "folder" ? -1 : 1));
}

/** Builds the folder tree of `files` under one node; `strip` is removed from each path first. */
function buildInto(root: FolderNode, files: readonly ChangeTreeFile[], strip: string) {
  for (const file of files) {
    const parts = file.path.slice(strip.length).split("/");
    const name = parts.pop() ?? file.path;
    let node = root;
    let key = root.key;
    for (const part of parts) {
      key = `${key}/${part}`;
      let next = node.children.find((child): child is FolderNode => child.kind === "folder" && child.key === key);
      if (!next) {
        next = folder(key, part);
        node.children.push(next);
      }
      node = next;
    }
    node.children.push({ kind: "file", key: `file:${file.id}`, name, file });
  }
}

/** Folder counts and totals, single-child folder chains compressed into one row, children sorted. */
function finish(node: FolderNode): FolderNode {
  node.children = node.children.map((child) => (child.kind === "folder" ? finish(child) : child));
  for (const child of node.children) {
    if (child.kind === "folder") {
      node.files += child.files;
      node.added += child.added;
      node.removed += child.removed;
    } else {
      node.files += 1;
      node.added += child.file.added ?? 0;
      node.removed += child.file.removed ?? 0;
    }
  }
  node.children = node.children.map((child) => {
    let current = child;
    while (current.kind === "folder" && current.children.length === 1 && current.children[0]?.kind === "folder") {
      const only = current.children[0] as FolderNode;
      current = { ...only, name: `${current.name}/${only.name}` };
    }
    return current;
  });
  sortNodes(node.children);
  return node;
}

export function buildTree(files: readonly ChangeTreeFile[], groupBy: ChangeTreeGrouping, pinned: ChangeTreePin | undefined): TreeNode[] {
  const prefix = pinnedPrefix(pinned);
  const pinnedFiles = prefix ? files.filter((file) => file.path.startsWith(prefix)) : [];
  const rest = prefix ? files.filter((file) => !file.path.startsWith(prefix)) : [...files];
  if (groupBy === "flat") {
    const byPath = (a: ChangeTreeFile, b: ChangeTreeFile) => a.path.localeCompare(b.path);
    return [...pinnedFiles.sort(byPath), ...rest.sort(byPath)].map((file) => ({
      kind: "file",
      key: `file:${file.id}`,
      name: file.path,
      file,
    }));
  }
  const nodes: TreeNode[] = [];
  if (pinnedFiles.length > 0 && pinned) {
    const group = folder("pinned:", pinned.label);
    buildInto(group, pinnedFiles, prefix);
    nodes.push(finish(group));
  }
  const root = folder("root:", "");
  buildInto(root, rest, "");
  nodes.push(...finish(root).children);
  return nodes;
}

function filesOf(nodes: readonly TreeNode[]): ChangeTreeFile[] {
  return nodes.flatMap((node) => (node.kind === "file" ? [node.file] : filesOf(node.children)));
}

/** The files in the order the navigator shows them, collapsed folders included: for next and previous file. */
export function orderChangeFiles(
  files: readonly ChangeTreeFile[],
  groupBy: ChangeTreeGrouping = "folder",
  pinned?: ChangeTreePin,
): ChangeTreeFile[] {
  return filesOf(buildTree(files, groupBy, pinned));
}

export function visibleRows(nodes: readonly TreeNode[], collapsed: ReadonlySet<string>, level = 1, parent?: string): Row[] {
  return nodes.flatMap((node, i) => {
    const row: Row = { node, level, position: i + 1, size: nodes.length, parent };
    if (node.kind === "folder" && !collapsed.has(node.key)) {
      return [row, ...visibleRows(node.children, collapsed, level + 1, node.key)];
    }
    return [row];
  });
}

/** The folder keys that hold the file with this id. */
export function ancestors(nodes: readonly TreeNode[], id: string, trail: string[] = []): string[] | null {
  for (const node of nodes) {
    if (node.kind === "file") {
      if (node.file.id === id) return trail;
    } else {
      const found = ancestors(node.children, id, [...trail, node.key]);
      if (found) return found;
    }
  }
  return null;
}

