import { useEffect, useMemo, useRef, useState, type CSSProperties, type KeyboardEvent } from "react";
import styles from "./ChangeTree.module.css";
import {
  ancestors,
  buildTree,
  visibleRows,
  type ChangeTreeFile,
  type ChangeTreeGrouping,
  type ChangeTreePin,
  type FolderNode,
} from "./changeTreeModel";
import type { DiffScope, DiffStatus } from "./Diff";
import { formatNumber } from "./internal";
import { Pill } from "./Pill";
import { PixelIcon } from "./PixelIcon";
import type { StateTone } from "./types";

export interface ChangeTreeProps {
  /** Names the navigator for assistive technology: "Changed files". */
  label: string;
  files: readonly ChangeTreeFile[];
  /** `folder` (default) is a tree with compressed folders and their totals; `flat` is a list of paths. */
  groupBy?: ChangeTreeGrouping;
  pinned?: ChangeTreePin;
  /** The file whose diff is shown. Its folders open, and it is the navigator's tab stop. */
  selectedId?: string;
  /** A file was chosen: by click, Enter, Space or o. */
  onSelect: (id: string) => void;
}

const statusTone: Record<DiffStatus, StateTone> = { added: "ok", modified: "idle", deleted: "bad", renamed: "idle" };

const scopeWords: Record<DiffScope, string> = {
  committed: "committed",
  uncommitted: "not committed",
  untracked: "untracked, not committed",
};

function counts(added: number | undefined, removed: number | undefined) {
  if (added === undefined && removed === undefined) return null;
  return (
    <span className={styles.counts} aria-hidden="true">
      {added ? <span>+{formatNumber(added)}</span> : null}
      {removed ? <span>−{formatNumber(removed)}</span> : null}
      {!added && !removed ? <span>±0</span> : null}
    </span>
  );
}

function fileLabel(file: ChangeTreeFile): string {
  const words = [file.path, file.oldPath ? `renamed from ${file.oldPath}` : file.status];
  if (file.binary) words.push("binary");
  else if (file.added !== undefined || file.removed !== undefined) {
    words.push(`${formatNumber(file.added ?? 0)} added, ${formatNumber(file.removed ?? 0)} removed`);
  }
  if (file.scope && file.scope !== "committed") words.push(scopeWords[file.scope]);
  if (file.changedSinceViewed) words.push("changed since viewed");
  else if (file.viewed) words.push("viewed");
  return words.join(", ");
}

function folderLabel(node: FolderNode): string {
  const words = [`${node.name}${node.key.startsWith("pinned:") ? "" : "/"}`, `${node.files} ${node.files === 1 ? "file" : "files"}`];
  if (node.added || node.removed) words.push(`${formatNumber(node.added)} added, ${formatNumber(node.removed)} removed`);
  return words.join(", ");
}

/**
 * The changed files of a run, to move between diffs: a tree of compressed
 * folders with their totals (role tree), or a flat list of paths (role
 * listbox). Arrows move, Left and Right close and open folders, Enter or Space
 * opens a file. Navigation, not a growing resource list, so it is not a DataTable.
 */
export function ChangeTree({ label, files, groupBy = "folder", pinned, selectedId, onSelect }: ChangeTreeProps) {
  const nodes = useMemo(() => buildTree(files, groupBy, pinned), [files, groupBy, pinned]);
  const [collapsed, setCollapsed] = useState<ReadonlySet<string>>(() => new Set());
  const rows = useMemo(() => visibleRows(nodes, collapsed), [nodes, collapsed]);
  const [focusKey, setFocusKey] = useState<string>();
  const items = useRef(new Map<string, HTMLLIElement>());
  const tree = groupBy === "folder";
  const selectedKey = selectedId === undefined ? undefined : `file:${selectedId}`;

  // The selected file's folders open, and it becomes the tab stop and comes into view.
  useEffect(() => {
    if (selectedId === undefined) return;
    const trail = ancestors(nodes, selectedId);
    if (trail?.some((key) => collapsed.has(key))) {
      setCollapsed((current) => new Set([...current].filter((key) => !trail.includes(key))));
    }
    setFocusKey(`file:${selectedId}`);
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only when the selection or the files change
  }, [selectedId, nodes]);

  useEffect(() => {
    if (selectedKey) items.current.get(selectedKey)?.scrollIntoView?.({ block: "nearest" });
  }, [selectedKey, rows]);

  const tabStop = rows.find((row) => row.node.key === focusKey)?.node.key ?? (rows.find((row) => row.node.key === selectedKey) ?? rows[0])?.node.key;

  function focusRow(key: string | undefined) {
    if (!key) return;
    setFocusKey(key);
    items.current.get(key)?.focus();
  }

  function toggle(key: string, open?: boolean) {
    setCollapsed((current) => {
      const next = new Set(current);
      const shouldOpen = open ?? next.has(key);
      if (shouldOpen) next.delete(key);
      else next.add(key);
      return next;
    });
  }

  function onKeyDown(event: KeyboardEvent<HTMLLIElement>, index: number) {
    const row = rows[index];
    if (!row) return;
    const node = row.node;
    let handled = true;
    switch (event.key) {
      case "ArrowDown":
        focusRow(rows[Math.min(index + 1, rows.length - 1)]?.node.key);
        break;
      case "ArrowUp":
        focusRow(rows[Math.max(index - 1, 0)]?.node.key);
        break;
      case "Home":
        focusRow(rows[0]?.node.key);
        break;
      case "End":
        focusRow(rows[rows.length - 1]?.node.key);
        break;
      case "ArrowRight":
        if (node.kind !== "folder") handled = false;
        else if (collapsed.has(node.key)) toggle(node.key, true);
        else focusRow(rows[index + 1]?.node.key);
        break;
      case "ArrowLeft":
        if (node.kind === "folder" && !collapsed.has(node.key)) toggle(node.key, false);
        else if (row.parent) focusRow(row.parent);
        else handled = false;
        break;
      case "Enter":
      case " ":
      case "o":
        if (node.kind === "file") onSelect(node.file.id);
        else toggle(node.key);
        break;
      default:
        handled = false;
    }
    if (handled) {
      event.preventDefault();
      event.stopPropagation();
    }
  }

  if (rows.length === 0) {
    return <p className={styles.none}>No files to show.</p>;
  }

  return (
    <ul className={styles.tree} role={tree ? "tree" : "listbox"} aria-label={label} data-group={groupBy}>
      {rows.map((row, index) => {
        const node = row.node;
        const setRef = (el: HTMLLIElement | null) => {
          if (el) items.current.set(node.key, el);
          else items.current.delete(node.key);
        };
        const level = { "--tree-level": tree ? row.level - 1 : 0 } as CSSProperties;
        const keys = (event: KeyboardEvent<HTMLLIElement>) => onKeyDown(event, index);
        if (node.kind === "folder") {
          const open = !collapsed.has(node.key);
          return (
            <li
              key={node.key}
              ref={setRef}
              tabIndex={node.key === tabStop ? 0 : -1}
              className={styles.item}
              style={level}
              onFocus={() => setFocusKey(node.key)}
              onKeyDown={keys}
              role="treeitem"
              aria-selected={false}
              aria-level={row.level}
              aria-setsize={row.size}
              aria-posinset={row.position}
              aria-expanded={open}
              aria-label={folderLabel(node)}
              data-kind="folder"
              data-pinned={node.key.startsWith("pinned:") || undefined}
              title={node.name}
              onClick={() => {
                setFocusKey(node.key);
                toggle(node.key);
              }}
            >
              <span className={styles.chevron} aria-hidden="true">
                <PixelIcon name="chevron-down" size="sm" color="inherit" />
              </span>
              <span className={styles.name}>
                {node.name}
                {node.key.startsWith("pinned:") ? "" : "/"}
              </span>
              <span className={styles.meta} aria-hidden="true">
                {node.files}
              </span>
              {counts(node.added, node.removed)}
            </li>
          );
        }
        const file = node.file;
        const selected = node.key === selectedKey;
        const renamedFrom = file.oldPath ? (tree ? file.oldPath.split("/").pop() : file.oldPath) : "";
        return (
          // The role is treeitem or option, both interactive; the linter cannot read a role chosen at run time.
          // eslint-disable-next-line jsx-a11y/no-noninteractive-element-interactions
          <li
            key={node.key}
            ref={setRef}
            tabIndex={node.key === tabStop ? 0 : -1}
            className={styles.item}
            style={level}
            onFocus={() => setFocusKey(node.key)}
            onKeyDown={keys}
            role={tree ? "treeitem" : "option"}
            aria-level={tree ? row.level : undefined}
            aria-setsize={tree ? row.size : undefined}
            aria-posinset={tree ? row.position : undefined}
            aria-selected={selected}
            aria-label={fileLabel(file)}
            data-kind="file"
            title={file.oldPath ? `${file.oldPath} → ${file.path}` : file.path}
            onClick={() => {
              setFocusKey(node.key);
              onSelect(file.id);
            }}
          >
            <span aria-hidden="true" className={styles.mark}>
              <Pill tone={statusTone[file.status]} form="letter" letter={file.binary && file.status === "modified" ? "B" : undefined}>
                {file.binary && file.status === "modified" ? "binary" : file.status}
              </Pill>
            </span>
            <span className={styles.name}>
              {node.name}
              {renamedFrom ? <span className={styles.from}> ← {renamedFrom}</span> : null}
            </span>
            {file.binary ? (
              <span className={styles.meta} aria-hidden="true">
                binary
              </span>
            ) : (
              counts(file.added, file.removed)
            )}
            <span className={styles.flags} aria-hidden="true">
              {file.scope === "uncommitted" || file.scope === "untracked" ? (
                <span className={styles.pending} title={scopeWords[file.scope]}>
                  ●
                </span>
              ) : null}
              {file.changedSinceViewed ? (
                <span className={styles.changed} title="changed since viewed">
                  ↻
                </span>
              ) : file.viewed ? (
                <span className={styles.viewed} title="viewed">
                  <PixelIcon name="check" size="sm" color="inherit" />
                </span>
              ) : null}
            </span>
          </li>
        );
      })}
    </ul>
  );
}
