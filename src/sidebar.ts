import { invoke } from "@tauri-apps/api/core";
import { open, ask } from "@tauri-apps/plugin-dialog";
import { prefs, fileName, dirName, samePath, isInside, joinPath, invalidName, folderName, rootLabel } from "./prefs";
import { showMenu, showMenuAt, type MenuItem } from "./menu";
import { openPalette, fuzzy } from "./palette";
import { pathItems, reportError, toast } from "./actions";

/** `doc`: Inkwell opens it (other files are listed with "Show all files"); `cloud`: online-only in OneDrive. */
type Entry = { name: string; path: string; dir: boolean; doc: boolean; cloud: boolean };

export type SidebarHost = {
  /** Single click opens in the temporary tab; `keep` (double-click) opens a regular one. */
  open(path: string, keep?: boolean): void;
  currentPath(): string | null;
  /** A file or folder moved; `from` may be an ancestor of the open document. */
  renamed(from: string, to: string): void;
  /** A file or folder went to the Recycle Bin. */
  deleted(path: string): void;
  /** A deleted file or folder came back from the Recycle Bin (Undo). */
  restored(path: string): void;
  /** The sidebar's folders changed (added, removed, or the followed folder moved on). */
  foldersChanged(): void;
};

const MAX_RECENT = 12;
const MAX_RECENT_FOLDERS = 8;

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

/** The text a new markdown file starts with: a heading from its name, unless turned off in the folder menu. */
export function newFileText(path: string) {
  if (!prefs.get("newFileHeading", true) || !/\.(md|markdown|mdown|mkd)$/i.test(path)) return "";
  return `# ${fileName(path).replace(/\.[^.]+$/, "")}\n\n`;
}

/** The daily notes subfolder, relative to the root (empty for the root itself). */
export const dailyFolder = () => prefs.get("dailyFolder", "");

/** Replace a leading `from` path prefix with `to` (for renamed folders). */
function rebase(path: string, from: string, to: string) {
  return isInside(path, from) ? to + path.slice(from.length) : path;
}

/** The folders the user opened, from prefs (older versions kept just one, as `folder`). */
function savedFolders(): string[] {
  const folders = prefs.get<string[] | null>("folders", null);
  if (folders) return folders;
  const folder = prefs.get<string | null>("folder", null);
  return folder ? [folder] : [];
}

/**
 * Left sidebar: recent files plus a lazily-expanded tree of the open folders,
 * with VS Code-style inline create and rename. With no folder opened, the
 * tree follows the open document's folder; opened folders stay put. With
 * more than one folder open, each is a collapsible top-level row.
 */
export function createSidebar(host: SidebarHost) {
  const body = $("body");
  const recentList = $("recent-list");
  const recentSection = $("recent-section");
  const tree = $("tree");
  const folderLabel = $("folder-name");

  let recent = prefs.get<string[]>("recent", []);
  /** Pinned files stay at the top of Recent and never age out. */
  let pinned = prefs.get<string[]>("pinned", []);
  let recentFolders = prefs.get<string[]>("recentFolders", []);
  const key = (path: string) => path.toLowerCase();
  /** Folders the user opened or added, in sidebar order: opening a file elsewhere doesn't replace them. */
  let folders = savedFolders();
  /** With no folder opened, the folder of the open document. */
  let follow: string | null = null;
  /** The tree's top-level folders. */
  const roots = () => (folders.length ? folders : follow ? [follow] : []);
  /** More than one folder: each gets a collapsible root row. */
  const multi = () => roots().length > 1;
  /** The innermost root holding `path` (folders can sit inside each other), or null. */
  const rootOf = (path: string | null) =>
    path ? (roots().filter((r) => isInside(path, r)).sort((a, b) => b.length - a.length)[0] ?? null) : null;
  /** The folder new files, daily notes and Save As go to: the one holding the open document, else the first. */
  const primary = () => rootOf(host.currentPath()) ?? roots()[0] ?? null;
  /** Root rows the user collapsed (keys), when several folders are open. */
  const collapsed = new Set(prefs.get<string[]>("collapsedFolders", []));
  let active: string | null = null;
  /** The tree row with keyboard focus (roving tabindex); follows the open file while the tree isn't focused. */
  let selected: string | null = null;
  /**
   * The root `selected` was shown under. With a folder open that's also a
   * subfolder of another open folder, the same path has two rows (the root
   * row, and an ordinary row in the outer folder); this tells them apart.
   */
  let selectedUnder: string | null = null;
  /** Select `path` without a row in hand: it's taken to be under its innermost root. */
  function selectPath(path: string | null) {
    selected = path;
    selectedUnder = rootOf(path);
  }
  const savedExpanded = (root: string) => prefs.get<Record<string, string[]>>("expanded", {})[key(root)] ?? [];
  let expanded = new Set<string>(roots().flatMap(savedExpanded));
  let editing = false; // suppress refreshes while an inline input is open
  /** List every file, not just documents; the others open in their default app. */
  let showAll = prefs.get("showAllFiles", false);

  function setVisible(on: boolean) {
    body.classList.toggle("sidebar-hidden", !on);
    prefs.set("sidebar", on);
  }
  setVisible(prefs.get("sidebar", true));
  const visible = () => !body.classList.contains("sidebar-hidden");

  // ---- Recent -------------------------------------------------------------

  const isPinned = (path: string) => pinned.some((p) => samePath(p, path));
  /** Pinned files, then the most recent others. */
  const recentFiles = () => [...pinned, ...recent.filter((p) => !isPinned(p)).slice(0, MAX_RECENT)];

  function renderRecent() {
    const files = recentFiles();
    recentList.replaceChildren(
      ...files.map((path) => {
        const li = document.createElement("li");
        li.className = "sb-item";
        li.classList.toggle("active", samePath(path, active));
        li.title = path;
        li.dataset.path = path;
        const name = document.createElement("span");
        name.className = "sb-name";
        name.textContent = fileName(path);
        const where = document.createElement("span");
        where.className = "sb-meta";
        where.textContent = fileName(dirName(path));
        li.append(name, where);
        if (isPinned(path)) {
          const pin = Object.assign(document.createElement("span"), { className: "glyph sb-pin", innerHTML: "&#xE718;" });
          pin.title = "Pinned";
          li.append(pin);
        }
        li.addEventListener("click", () => host.open(path));
        li.addEventListener("dblclick", () => host.open(path, true));
        return li;
      }),
    );
    recentSection.hidden = files.length === 0;
  }

  function setRecent(next: string[]) {
    recent = next.slice(0, MAX_RECENT + pinned.length);
    prefs.set("recent", recent);
    renderRecent();
  }

  function setPinned(next: string[]) {
    pinned = next;
    prefs.set("pinned", pinned);
    renderRecent();
  }

  const togglePin = (path: string) => setPinned(isPinned(path) ? pinned.filter((p) => !samePath(p, path)) : [...pinned, path]);
  const addRecent = (path: string) => setRecent([path, ...recent.filter((p) => !samePath(p, path))]);
  const removeRecent = (path: string) => {
    if (pinned.some((p) => isInside(p, path))) setPinned(pinned.filter((p) => !isInside(p, path)));
    setRecent(recent.filter((p) => !isInside(p, path)));
  };

  recentList.addEventListener("contextmenu", (e) => {
    const li = (e.target as HTMLElement).closest<HTMLElement>(".sb-item");
    if (!li) return;
    e.preventDefault();
    const path = li.dataset.path!;
    showMenu(
      [
        { label: "Open", action: () => host.open(path, true) },
        { label: isPinned(path) ? "Unpin" : "Pin to top", action: () => togglePin(path) },
        { label: "Remove from recent", action: () => removeRecent(path) },
        "-",
        ...pathItems(path, { dir: false, root: rootOf(path), doc: host.currentPath() }),
      ],
      e.clientX,
      e.clientY,
    );
  });

  // ---- Folder tree --------------------------------------------------------

  function makeRow(depth: number, dir: boolean, glyph: string) {
    const row = document.createElement("div");
    row.className = `sb-item ${dir ? "is-dir" : "is-file"}`;
    row.setAttribute("role", "treeitem");
    row.style.paddingLeft = `${10 + depth * 14}px`;
    row.dataset.depth = String(depth);
    const icon = document.createElement("span");
    icon.className = "glyph sb-icon";
    icon.innerHTML = glyph;
    row.append(icon);
    return row;
  }

  // Listings are cached per folder, so expanding one folder or creating a
  // file lists just that folder. Window focus and Refresh list them all again.
  const listings = new Map<string, Entry[]>();
  /** Folders whose last listing failed (gone, or no access). */
  const unlistable = new Set<string>();
  /** Bumped by every invalidation, so a listing that was in flight then isn't cached. */
  let listingGen = 0;

  /** Forget the listings of `dirs` (all of them if none are given) so the next refresh re-lists them. */
  function invalidate(...dirs: string[]) {
    listingGen++;
    if (dirs.length === 0) listings.clear();
    for (const d of dirs) listings.delete(key(d));
  }

  /** A folder's entries, or null if it couldn't be listed (so it's tried again next refresh). */
  async function list(dir: string): Promise<Entry[] | null> {
    try {
      return await invoke<Entry[]>("list_dir", { path: dir, all: showAll });
    } catch {
      return null;
    }
  }

  /** List `dir` and every expanded folder below it that isn't cached, a level at a time and each level in parallel. */
  async function load(dir: string) {
    let level = [dir];
    while (level.length) {
      const missing = level.filter((d) => !listings.has(key(d)));
      const gen = listingGen;
      const lists = await Promise.all(missing.map(list));
      if (gen !== listingGen) return; // invalidated meanwhile: the refresh that follows lists again
      missing.forEach((d, i) => {
        const entries = lists[i];
        if (entries) listings.set(key(d), entries);
        if (entries) unlistable.delete(key(d));
        else unlistable.add(key(d));
      });
      level = level.flatMap((d) => (listings.get(key(d)) ?? []).filter((e) => e.dir && expanded.has(e.path)).map((e) => e.path));
    }
  }

  function entryRow(e: Entry, depth: number, under: string) {
    const isOpen = e.dir && expanded.has(e.path);
    const row = makeRow(depth, e.dir, e.dir ? (isOpen ? "&#xE70D;" : "&#xE76C;") : "&#xE8A5;");
    row.title = e.path;
    row.dataset.path = e.path;
    row.dataset.under = under;
    row.dataset.dir = String(e.dir);
    if (!e.dir && !e.doc) {
      row.dataset.other = "true";
      row.classList.add("is-other");
      row.querySelector(".sb-icon")!.innerHTML = "&#xE7C3;";
    }
    row.tabIndex = -1;
    row.setAttribute("aria-level", String(depth + 1));
    row.setAttribute("aria-selected", "false");
    const name = document.createElement("span");
    name.className = "sb-name";
    name.textContent = e.name;
    row.append(name);
    if (e.cloud) {
      const cloud = Object.assign(document.createElement("span"), { className: "glyph sb-cloud", innerHTML: "&#xE753;" });
      cloud.title = "Online-only (OneDrive): opening it downloads it";
      row.append(cloud);
    }
    if (e.dir) row.setAttribute("aria-expanded", String(isOpen));
    else row.classList.toggle("active", samePath(e.path, active));
    return row;
  }

  /** The rows below `dir`, which is in the root `under`. */
  function rowsFor(dir: string, depth: number, under: string): HTMLElement[] {
    return (listings.get(key(dir)) ?? []).flatMap((e) => [
      entryRow(e, depth, under),
      ...(e.dir && expanded.has(e.path) ? rowsFor(e.path, depth + 1, under) : []),
    ]);
  }

  const rootOpen = (root: string) => !collapsed.has(key(root));

  /** The top-level row of an open folder, when several are open. */
  function rootRow(root: string) {
    const open = rootOpen(root);
    const row = makeRow(0, true, open ? "&#xE70D;" : "&#xE76C;");
    row.classList.add("is-root");
    row.title = root;
    row.dataset.path = root;
    row.dataset.under = root;
    row.dataset.dir = "true";
    row.dataset.root = "true";
    row.tabIndex = -1;
    row.setAttribute("aria-level", "1");
    row.setAttribute("aria-selected", "false");
    row.setAttribute("aria-expanded", String(open));
    const name = Object.assign(document.createElement("span"), { className: "sb-name", textContent: folderName(root) });
    // The parent folder's name, only to tell apart two open folders with the same name.
    const label = rootLabel(root, roots());
    const where = Object.assign(document.createElement("span"), { className: "sb-meta", textContent: label === folderName(root) ? "" : folderName(dirName(root)) });
    row.append(name, where);
    return row;
  }

  function emptyRow(text: string, depth: number, root: string) {
    const empty = document.createElement("div");
    empty.dataset.dropInto = root;
    empty.className = "sb-empty";
    empty.style.paddingLeft = `${10 + depth * 14}px`;
    empty.textContent = text;
    return empty;
  }

  /** The rows under `root`, or a note when there are none. */
  function rootRows(root: string, depth: number): HTMLElement[] {
    const rows = rowsFor(root, depth, root);
    if (rows.length) return rows;
    return [emptyRow(unlistable.has(key(root)) ? "Can't open this folder" : "No documents here", depth, root)];
  }

  let refreshSeq = 0;
  /** Redraw the tree; `reload` lists every folder again instead of using cached listings. */
  async function refresh(reload = false) {
    if (reload) invalidate();
    if (editing) return;
    const seq = ++refreshSeq;
    const rs = roots();
    $<HTMLButtonElement>("btn-new-file").disabled = rs.length === 0;
    if (rs.length === 0) {
      folderLabel.textContent = "No folder";
      folderLabel.title = "";
      tree.replaceChildren();
      return;
    }
    folderLabel.textContent = rs.length === 1 ? folderName(rs[0]) : `${rs.length} folders`;
    folderLabel.title = rs.join("\n");
    const several = rs.length > 1;
    await Promise.all(rs.filter((r) => !several || rootOpen(r)).map(load));
    if (seq !== refreshSeq || editing || rs.join("\n") !== roots().join("\n")) return;
    const rows = several ? rs.flatMap((r) => [rootRow(r), ...(rootOpen(r) ? rootRows(r, 1) : [])]) : rootRows(rs[0], 0);
    const hadFocus = tree.contains(document.activeElement);
    tree.replaceChildren(...rows);
    select(rowOf(selected, selectedUnder) ?? (hadFocus ? (visibleRows()[0] ?? null) : null), hadFocus);
  }

  // ---- Keyboard ------------------------------------------------------------

  const visibleRows = () => [...tree.querySelectorAll<HTMLElement>(".sb-item[data-path]")].filter((r) => !r.hidden);
  /**
   * The row showing `path` under the root `under` (by default its innermost
   * root, which for an open folder is its own root row), or else any row showing it.
   */
  function rowOf(path: string | null, under = rootOf(path)) {
    if (!path) return null;
    const rows = [...tree.querySelectorAll<HTMLElement>(`.sb-item[data-path="${CSS.escape(path)}"]`)];
    return rows.find((r) => samePath(r.dataset.under ?? null, under)) ?? rows[0] ?? null;
  }

  /** Select `row` (and focus it, if asked). The selected row, or else the first, is the tree's one Tab stop. */
  function select(row: HTMLElement | null, focus = true) {
    const rows = visibleRows();
    for (const r of rows) {
      r.tabIndex = -1;
      r.setAttribute("aria-selected", "false");
    }
    const stop = row ?? rows[0];
    if (stop) stop.tabIndex = 0;
    if (!row) return;
    selected = row.dataset.path!;
    selectedUnder = row.dataset.under ?? null;
    row.setAttribute("aria-selected", "true");
    if (focus) {
      row.focus({ preventScroll: true });
      row.scrollIntoView({ block: "nearest" });
    }
  }

  tree.addEventListener("keydown", (e) => {
    if (editing || e.ctrlKey || e.altKey || e.metaKey) return;
    const row = (e.target as HTMLElement).closest<HTMLElement>(".sb-item[data-path]");
    if (!row) return;
    const rows = visibleRows();
    const i = rows.indexOf(row);
    const path = row.dataset.path!;
    const isDir = row.dataset.dir === "true";
    const isRoot = !!row.dataset.root;
    const isOpen = isDir && rowOpen(row);
    const next = rows[i + 1];
    const depth = Number(row.dataset.depth);
    switch (e.key) {
      case "ArrowDown":
        select(next ?? row);
        break;
      case "ArrowUp":
        select(rows[i - 1] ?? row);
        break;
      case "Home":
        select(rows[0]);
        break;
      case "End":
        select(rows[rows.length - 1]);
        break;
      case "ArrowRight":
        if (isDir && !isOpen) setRowOpen(row, true);
        else if (isOpen && next && Number(next.dataset.depth) > depth) select(next);
        break;
      case "ArrowLeft":
        if (isOpen) setRowOpen(row, false);
        else select(rows.slice(0, i).reverse().find((r) => Number(r.dataset.depth) < depth) ?? row); // the parent row
        break;
      case "Enter":
        if (isDir) setRowOpen(row, !isOpen);
        else openRow(row, true);
        break;
      case " ":
        if (isDir) setRowOpen(row, !isOpen);
        else if (!row.dataset.other) host.open(path);
        break;
      case "F2":
        if (!isRoot) startRename(path);
        break;
      case "Delete":
        if (!isRoot) void remove(path, isDir);
        break;
      default:
        return;
    }
    e.preventDefault();
  });

  // Expanded folders are remembered per root, across restarts.
  const MAX_REMEMBERED_ROOTS = 30;

  function saveExpanded() {
    const rs = roots();
    if (!rs.length) return;
    const all = prefs.get<Record<string, string[]>>("expanded", {});
    for (const root of rs) {
      delete all[key(root)]; // re-insert so the most recent roots are last
      all[key(root)] = [...expanded].filter((p) => isInside(p, root) && !samePath(p, root));
    }
    const keys = Object.keys(all);
    for (const k of keys.slice(0, Math.max(0, keys.length - MAX_REMEMBERED_ROOTS))) delete all[k];
    prefs.set("expanded", all);
  }

  function setExpanded(path: string, open: boolean) {
    if (open === expanded.has(path)) return;
    if (open) {
      expanded.add(path);
      invalidate(path); // a folder being opened is worth listing fresh
    } else expanded.delete(path);
    saveExpanded();
    void refresh();
  }

  /** Open or close a root row (several folders open). */
  function setRootOpen(root: string, open: boolean) {
    if (open === rootOpen(root)) return;
    if (open) {
      collapsed.delete(key(root));
      invalidate(root);
    } else collapsed.add(key(root));
    prefs.set("collapsedFolders", [...collapsed]);
    void refresh();
  }

  const rowOpen = (row: HTMLElement) => (row.dataset.root ? rootOpen(row.dataset.path!) : expanded.has(row.dataset.path!));
  const setRowOpen = (row: HTMLElement, open: boolean) =>
    row.dataset.root ? setRootOpen(row.dataset.path!, open) : setExpanded(row.dataset.path!, open);

  /** Show `dir`'s contents: expand it, or open its root row. A lone root needs nothing. */
  function reveal(dir: string) {
    if (roots().some((r) => samePath(r, dir))) {
      if (multi()) setRootOpen(dir, true);
    } else setExpanded(dir, true);
  }

  /** With no folder opened, follow the open document's folder `dir`. */
  function setFollow(dir: string | null) {
    if (!samePath(dir, follow)) {
      expanded = new Set(dir ? savedExpanded(dir) : []);
      invalidate();
      follow = dir;
      host.foldersChanged();
    }
    void refresh();
  }

  /** Make `next` the opened folders (none: follow the open document again). */
  function setFolders(next: string[]) {
    next = next.filter((d, i) => next.findIndex((o) => samePath(o, d)) === i);
    const before = roots().join("\n");
    folders = next;
    prefs.set("folders", folders);
    prefs.set("folder", folders[0] ?? null); // for older versions, which keep one folder
    for (const dir of [...folders].reverse()) {
      recentFolders = [dir, ...recentFolders.filter((p) => !samePath(p, dir))];
    }
    recentFolders = recentFolders.slice(0, Math.max(MAX_RECENT_FOLDERS, folders.length));
    prefs.set("recentFolders", recentFolders);
    const doc = host.currentPath();
    follow = folders.length === 0 && doc ? dirName(doc) : null;
    if (roots().join("\n") !== before) {
      expanded = new Set(roots().flatMap(savedExpanded));
      invalidate();
      host.foldersChanged();
    }
    void refresh();
  }

  /** Open `dirs` beside the folders already open (or the followed folder). */
  function addFolders(dirs: string[]) {
    setFolders([...roots(), ...dirs]);
    setVisible(true);
  }

  /** Take `dir` out of the sidebar (the folder itself is untouched). */
  function removeFolder(dir: string) {
    collapsed.delete(key(dir));
    prefs.set("collapsedFolders", [...collapsed]);
    if (folders.some((f) => samePath(f, dir))) {
      const before = folders;
      setFolders(folders.filter((f) => !samePath(f, dir)));
      toast(`Removed ${folderName(dir)} from the sidebar`, { label: "Undo", run: () => setFolders(before) });
    } else if (samePath(dir, follow)) {
      follow = null;
      host.foldersChanged();
      void refresh();
    }
  }

  async function browseToAdd() {
    const picked = await open({ directory: true, multiple: true, defaultPath: primary() ?? undefined });
    const dirs = typeof picked === "string" ? [picked] : (picked ?? []);
    if (dirs.length) addFolders(dirs);
  }

  /** Add a folder: a recent one, or browse for others. */
  function chooseFolderToAdd() {
    const shown = roots();
    const recents = recentFolders.filter((p) => !shown.some((r) => samePath(r, p)));
    if (!recents.length) return void browseToAdd();
    openPalette({
      placeholder: "Add a folder to the sidebar",
      empty: "No recent folder matches",
      items: (q) => [
        ...recents.filter((dir) => fuzzy(q, dir)).map((dir) => ({ label: folderName(dir), detail: dirName(dir), run: () => addFolders([dir]) })),
        { label: "Browse…", detail: "Pick folders", sticky: true, run: browseToAdd },
      ],
    });
  }

  /** Remove one of the open folders from the sidebar. */
  function chooseFolderToRemove() {
    const shown = roots();
    if (shown.length === 0) return toast("No folder is open");
    if (shown.length === 1) return removeFolder(shown[0]);
    openPalette({
      placeholder: "Remove a folder from the sidebar",
      empty: "No open folder matches",
      items: (q) =>
        shown.filter((dir) => fuzzy(q, dir)).map((dir) => ({ label: folderName(dir), detail: dirName(dir), run: () => removeFolder(dir) })),
    });
  }

  /** Ask where daily notes go, as a folder relative to the root. */
  function chooseDailyFolder() {
    openPalette({
      placeholder: "Daily notes folder, relative to the open folder (empty for the folder itself)",
      empty: "",
      initial: dailyFolder(),
      items: (q) => {
        const sub = q.trim().replace(/\//g, "\\").replace(/^\\+|\\+$/g, "");
        const parts = sub ? sub.split("\\") : [];
        if (parts.some((p) => invalidName(p) || p === "." || p === "..")) {
          return [{ label: 'Use folder names separated by \\ or /, without .. or \\ / : * ? " < > |', run: chooseDailyFolder }];
        }
        return [{ label: sub ? `Put daily notes in ${sub}` : "Put daily notes in the open folder itself", run: () => prefs.set("dailyFolder", sub) }];
      },
    });
  }

  /** The folder header's menu: open, add, remove or switch folders, and tree options. */
  function folderMenu(): MenuItem[] {
    const others = recentFolders.filter((p) => !folders.some((f) => samePath(f, p)));
    return [
      { label: "Open folder…", action: () => $("btn-open-folder").click() },
      { label: "Add folder to sidebar…", action: chooseFolderToAdd },
      ...(folders.length ? ["-" as const] : []),
      ...folders.map((dir) => ({ label: `Remove ${folderName(dir)} from sidebar`, action: () => removeFolder(dir) })),
      ...(others.length ? ["-" as const] : []),
      ...others.map((dir) => ({ label: folderName(dir), shortcut: folderName(dirName(dir)), action: () => openFolder(dir) })),
      "-",
      { label: showAll ? "Show only documents" : "Show all files", action: () => setShowAll(!showAll) },
      {
        label: prefs.get("newFileHeading", true) ? "Start new files empty" : "Start new files with a heading",
        action: () => prefs.set("newFileHeading", !prefs.get("newFileHeading", true)),
      },
      { label: "Daily notes folder…", action: chooseDailyFolder },
      ...(others.length
        ? [
            "-" as const,
            {
              label: "Clear recent folders",
              action: () => {
                recentFolders = [...folders];
                prefs.set("recentFolders", recentFolders);
              },
            },
          ]
        : []),
    ];
  }

  tree.addEventListener("click", (e) => {
    const row = (e.target as HTMLElement).closest<HTMLElement>(".sb-item[data-path]");
    if (!row) return;
    const path = row.dataset.path!;
    select(row);
    if (row.dataset.dir === "true") setRowOpen(row, !rowOpen(row));
    else if (!row.dataset.other) host.open(path); // other files open on double-click, like Explorer
  });
  tree.addEventListener("dblclick", (e) => {
    const row = (e.target as HTMLElement).closest<HTMLElement>(".sb-item[data-path]");
    if (row && row.dataset.dir !== "true") openRow(row, true);
  });

  /** Open a file row: documents in a tab (temporary unless `keep`), other files in their default app. */
  function openRow(row: HTMLElement, keep: boolean) {
    const path = row.dataset.path!;
    if (row.dataset.other) invoke("open_default", { path }).catch(reportError);
    else host.open(path, keep);
  }

  function setShowAll(on: boolean) {
    showAll = on;
    prefs.set("showAllFiles", on);
    void refresh(true);
  }

  // ---- Inline create / rename --------------------------------------------

  /**
   * Show an editable row. Enter commits, Esc cancels, clicking away commits.
   * `commit` returns false to keep the input open (e.g. invalid name).
   */
  function inlineInput(opts: {
    place: (row: HTMLElement) => void;
    depth: number;
    dir: boolean;
    initial: string;
    /** Enter accepts `initial` unchanged (a suggested name for a new item); for a rename it's a no-op. */
    acceptInitial?: boolean;
    commit: (name: string) => Promise<boolean>;
    cleanup?: () => void;
  }) {
    editing = true;
    const row = makeRow(opts.depth, opts.dir, opts.dir ? "&#xE8B7;" : "&#xE8A5;");
    row.classList.add("sb-editing");
    const input = document.createElement("input");
    input.className = "sb-input";
    input.value = opts.initial;
    input.spellcheck = false;
    row.append(input);
    opts.place(row);
    input.focus();
    const dot = opts.dir ? -1 : opts.initial.lastIndexOf(".");
    input.setSelectionRange(0, dot > 0 ? dot : opts.initial.length);

    let finished = false;
    const finish = () => {
      if (finished) return;
      finished = true;
      editing = false;
      row.remove();
      opts.cleanup?.();
      void refresh();
    };
    // Enter and blur both commit, and blur can fire while a commit is still in
    // flight (or as the row is removed). Without this guard the second commit
    // re-creates the file and reports "already exists" for a file that was made.
    let committing = false;
    const tryCommit = async (enter = false) => {
      if (finished || committing) return;
      const name = input.value.trim();
      if (!name || (name === opts.initial && !(enter && opts.acceptInitial))) return finish();
      if (invalidName(name)) {
        input.classList.add("invalid");
        input.title = 'Names can\'t contain \\ / : * ? " < > | or end with a dot or space';
        return;
      }
      committing = true;
      try {
        if (await opts.commit(name)) finish();
      } finally {
        committing = false;
      }
    };
    input.addEventListener("input", () => input.classList.remove("invalid"));
    input.addEventListener("keydown", (e) => {
      e.stopPropagation();
      if (e.key === "Enter") void tryCommit(true);
      else if (e.key === "Escape") finish();
    });
    input.addEventListener("blur", () => {
      if (committing) return; // the in-flight commit decides whether the row closes
      void tryCommit().then(() => finished || finish());
    });
  }

  /** Where new items go: the folder itself, or the parent of a file. */
  async function createIn(dir: string, kind: "file" | "folder") {
    // One inline input at a time: another input's finish() refreshes the tree,
    // which would wipe this one's draft.
    if (editing) return;
    if (roots().some((r) => samePath(r, dir))) {
      if (multi() && !rootOpen(dir)) {
        collapsed.delete(key(dir));
        prefs.set("collapsedFolders", [...collapsed]);
        invalidate(dir);
      }
    } else if (!expanded.has(dir)) {
      expanded.add(dir);
      saveExpanded();
    }
    await refresh();
    // Suggest a name that isn't taken: untitled-2.md, New folder 2.
    const initial = await invoke<string>("free_name", { dir, name: kind === "folder" ? "New folder" : "untitled.md", folder: kind === "folder" });
    if (editing) return; // another input opened while the tree was loading
    const parentRow = rowOf(dir);
    const depth = parentRow ? Number(parentRow.dataset.depth) + 1 : 0;
    inlineInput({
      depth,
      dir: kind === "folder",
      initial,
      acceptInitial: true,
      place: (row) => (parentRow ? parentRow.after(row) : tree.prepend(row)),
      commit: async (name) => {
        // Add .md unless the name ends in a document extension ("v1.2" is a name, not a type).
        const path = joinPath(dir, kind === "file" ? await invoke<string>("document_name", { name }) : name);
        try {
          await invoke(kind === "file" ? "create_file" : "create_dir", kind === "file" ? { path, contents: newFileText(path) } : { path });
        } catch (err) {
          reportError(err);
          return false;
        }
        invalidate(dir);
        if (kind === "folder") {
          expanded.add(path);
          saveExpanded();
        } else queueMicrotask(() => host.open(path, true));
        return true;
      },
    });
  }

  function startRename(path: string) {
    if (editing) return;
    const row = tree.querySelector<HTMLElement>(`.sb-item[data-path="${CSS.escape(path)}"]`);
    if (!row) return;
    row.hidden = true;
    inlineInput({
      depth: Number(row.dataset.depth),
      dir: row.dataset.dir === "true",
      initial: fileName(path),
      place: (r) => row.after(r),
      cleanup: () => (row.hidden = false),
      commit: (name) => renameTo(path, name, row.dataset.dir === "true"),
    });
  }

  /** Rename `path` to `name` in the same folder. False (after reporting why) if it failed. */
  async function renameTo(path: string, name: string, isDir: boolean): Promise<boolean> {
    // Renaming notes.md to "plans" keeps it markdown: plans.md.
    const to = joinPath(dirName(path), isDir ? name : await invoke<string>("rename_name", { old: fileName(path), new: name }));
    try {
      await invoke("rename_path", { from: path, to });
    } catch (err) {
      reportError(err);
      return false;
    }
    invalidate(dirName(path), path);
    moved(path, to);
    void refresh();
    return true;
  }

  /** After `from` became `to` (renamed or moved): follow it in expanded folders, recents, the selection and open tabs. */
  function moved(from: string, to: string) {
    if (selected) selected = rebase(selected, from, to);
    if (selectedUnder) selectedUnder = rebase(selectedUnder, from, to);
    expanded = new Set([...expanded].map((p) => rebase(p, from, to)));
    saveExpanded();
    pinned = pinned.map((p) => rebase(p, from, to));
    prefs.set("pinned", pinned);
    setRecent(recent.map((p) => rebase(p, from, to)));
    if (active) active = rebase(active, from, to);
    // An open folder that sat inside another one moves with it.
    if (folders.some((f) => isInside(f, from))) setFolders(folders.map((f) => rebase(f, from, to)));
    host.renamed(from, to);
  }

  /** Move a file or folder into the folder `dir`. */
  async function move(from: string, dir: string) {
    if (samePath(dir, from) || samePath(dir, dirName(from))) return; // dropped where it already is
    if (isInside(dir, from)) return toast("Can't move a folder into itself");
    const to = joinPath(dir, fileName(from));
    try {
      await invoke("rename_path", { from, to });
    } catch (err) {
      // A move across drives can fail partway (a locked file): show what's there now.
      invalidate(dirName(from), dir, from);
      void refresh();
      return reportError(err);
    }
    invalidate(dirName(from), dir, from);
    moved(from, to);
    selectPath(to);
    reveal(dir);
    void refresh();
  }

  // ---- Drag to move ---------------------------------------------------------
  // Pointer events rather than HTML5 drag and drop, which the window's native
  // file-drop handling disables on Windows (the tab strip does the same).

  const DRAG_THRESHOLD = 5;
  let drag: { path: string; x: number; y: number; pointer: number; moving: boolean; target: string | null } | null = null;

  /**
   * The folder a drop at (x, y) goes into: a folder row (a root row too), a
   * file row's folder, or, with one folder open, that folder (blank space or the header).
   */
  function dropTarget(x: number, y: number): string | null {
    const el = document.elementFromPoint(x, y);
    const rs = roots();
    if (!rs.length || !el || !tree.parentElement!.contains(el)) return null;
    const empty = el.closest<HTMLElement>(".sb-empty[data-drop-into]");
    if (empty) return empty.dataset.dropInto!; // an empty root's placeholder
    const row = el.closest<HTMLElement>(".sb-item[data-path]");
    if (!row || !tree.contains(row)) return rs.length === 1 ? rs[0] : null;
    return row.dataset.dir === "true" ? row.dataset.path! : dirName(row.dataset.path!);
  }

  function showDropTarget(target: string | null) {
    tree.querySelector(".drop-target")?.classList.remove("drop-target");
    const lone = multi() ? null : (roots()[0] ?? null); // a lone root has no row: the whole tree lights up
    tree.classList.toggle("drop-root", target !== null && samePath(target, lone));
    if (target && !samePath(target, lone)) rowOf(target)?.classList.add("drop-target");
  }

  tree.addEventListener("pointerdown", (e) => {
    if (e.button !== 0 || editing) return;
    const row = (e.target as HTMLElement).closest<HTMLElement>(".sb-item[data-path]");
    // Root rows stay put: remove a folder from the sidebar rather than moving it.
    drag =
      row && !row.dataset.root
        ? { path: row.dataset.path!, x: e.clientX, y: e.clientY, pointer: e.pointerId, moving: false, target: null }
        : null;
  });
  tree.addEventListener("pointermove", (e) => {
    if (!drag || e.pointerId !== drag.pointer) return;
    if (!drag.moving) {
      if (Math.hypot(e.clientX - drag.x, e.clientY - drag.y) < DRAG_THRESHOLD) return;
      drag.moving = true;
      // Captured, the release lands on the tree itself, so it isn't also a click on the row.
      tree.setPointerCapture(e.pointerId);
      tree.classList.add("dragging");
    }
    drag.target = dropTarget(e.clientX, e.clientY);
    showDropTarget(drag.target);
  });
  const endDrag = (drop: boolean) => {
    const d = drag;
    drag = null;
    if (!d?.moving) return;
    tree.classList.remove("dragging");
    showDropTarget(null);
    if (drop && d.target) void move(d.path, d.target);
  };
  tree.addEventListener("pointerup", () => endDrag(true));
  tree.addEventListener("pointercancel", () => endDrag(false));

  async function remove(path: string, dir: boolean) {
    const ok = await ask(`Move ${dir ? "the folder " : ""}"${fileName(path)}" to the Recycle Bin?`, {
      title: "Inkwell",
      kind: "warning",
      okLabel: "Delete",
      cancelLabel: "Cancel",
    });
    if (!ok) return;
    try {
      await invoke("trash_path", { path });
    } catch (err) {
      return reportError(err);
    }
    removeRecent(path);
    host.deleted(path);
    if (folders.some((f) => isInside(f, path))) setFolders(folders.filter((f) => !isInside(f, path)));
    invalidate(dirName(path));
    void refresh();
    toast(`Deleted ${fileName(path)}`, { label: "Undo", run: () => restore(path) });
  }

  /** Copy a file next to itself ("name copy.md") and select the copy. */
  async function duplicate(path: string) {
    try {
      selectPath(await invoke<string>("copy_file", { from: path }));
    } catch (err) {
      return reportError(err);
    }
    invalidate(dirName(path));
    void refresh();
  }

  /** Undo a delete by restoring the item from the Recycle Bin. */
  async function restore(path: string) {
    try {
      await invoke("restore_path", { path });
    } catch (err) {
      return reportError(err);
    }
    invalidate(dirName(path));
    void refresh();
    host.restored(path);
    toast(`Restored ${fileName(path)}`);
  }

  tree.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    const rs = roots();
    if (!rs.length || editing) return;
    const row = (e.target as HTMLElement).closest<HTMLElement>(".sb-item[data-path]");
    const doc = host.currentPath();
    const showAllItem: MenuItem = { label: showAll ? "Show only documents" : "Show all files", action: () => setShowAll(!showAll) };
    let items: MenuItem[];
    if (!row && rs.length === 1) {
      const root = rs[0];
      items = [
        { label: "New file", action: () => createIn(root, "file") },
        { label: "New folder", action: () => createIn(root, "folder") },
        { label: "Refresh", action: () => refresh(true) },
        showAllItem,
        { label: "Add folder to sidebar…", action: chooseFolderToAdd },
        "-",
        ...pathItems(root, { dir: true, root, doc }),
      ];
    } else if (!row) {
      items = [{ label: "Add folder to sidebar…", action: chooseFolderToAdd }, { label: "Refresh", action: () => refresh(true) }, showAllItem];
    } else if (row.dataset.root) {
      const root = row.dataset.path!;
      items = [
        { label: "New file", action: () => createIn(root, "file") },
        { label: "New folder", action: () => createIn(root, "folder") },
        { label: "Refresh", action: () => refresh(true) },
        "-",
        { label: "Add folder to sidebar…", action: chooseFolderToAdd },
        { label: "Remove folder from sidebar", action: () => removeFolder(root) },
        "-",
        ...pathItems(root, { dir: true, root, doc }),
      ];
    } else {
      const path = row.dataset.path!;
      const dir = row.dataset.dir === "true";
      const target = dir ? path : dirName(path);
      const open = row.dataset.other ? "Open with default app" : "Open";
      items = [
        ...(dir ? [] : [{ label: open, action: () => openRow(row, true) }, "-" as const]),
        { label: "New file", action: () => createIn(target, "file") },
        { label: "New folder", action: () => createIn(target, "folder") },
        "-",
        { label: "Rename", shortcut: "F2", action: () => startRename(path) },
        ...(dir ? [] : [{ label: "Duplicate", action: () => duplicate(path) }]),
        { label: "Delete", shortcut: "Del", danger: true, action: () => remove(path, dir) },
        "-",
        ...pathItems(path, { dir, root: rootOf(path), doc }),
      ];
    }
    // From the keyboard (Shift+F10 or the menu key) the menu opens at the row.
    const at = e.clientX || e.clientY ? { x: e.clientX, y: e.clientY } : row ? { x: row.getBoundingClientRect().left + 24, y: row.getBoundingClientRect().bottom } : { x: 0, y: 0 };
    showMenu(items, at.x, at.y);
  });

  /** Called whenever the open document changes. */
  function setActive(path: string | null) {
    active = path;
    if (!tree.contains(document.activeElement)) selectPath(path);
    if (path) {
      addRecent(path);
      const root = rootOf(path);
      if (!root && !folders.length) setFollow(dirName(path));
      else if (!root) void refresh(); // outside the open folders: nothing to reveal
      else {
        // Reveal the file by expanding every folder between its root and it.
        let dir = dirName(path);
        while (isInside(dir, root) && dir.length > root.length) {
          expanded.add(dir);
          dir = dirName(dir);
        }
        saveExpanded();
        if (multi() && !rootOpen(root)) {
          collapsed.delete(key(root));
          prefs.set("collapsedFolders", [...collapsed]);
          invalidate(root);
        }
        void refresh();
      }
    } else {
      renderRecent();
      void refresh();
    }
  }

  /** Make `dir` the only open folder (Open folder, or a recent folder from the folder menu). */
  function openFolder(dir: string) {
    setFolders([dir]);
    setVisible(true);
  }

  $("btn-open-folder").addEventListener("click", async () => {
    const dir = await open({ directory: true, multiple: false, defaultPath: primary() ?? undefined });
    if (typeof dir === "string") openFolder(dir);
  });
  $("btn-new-file").addEventListener("click", () => {
    const dir = primary();
    if (dir) void createIn(dir, "file");
  });
  $("btn-folder-menu").addEventListener("click", (e) => showMenuAt(folderMenu(), e.currentTarget as HTMLElement));
  folderLabel.parentElement!.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    showMenu(folderMenu(), e.clientX, e.clientY);
  });

  // Pick up files created or renamed elsewhere when the window regains focus.
  window.addEventListener("focus", () => void refresh(true));

  renderRecent();
  void refresh();

  return {
    setActive,
    openFolder,
    /** Open folders beside the ones already open. */
    addFolders,
    /** Pick a folder to add (recent ones, or browse). */
    chooseFolderToAdd,
    /** Pick an open folder to remove from the sidebar. */
    chooseFolderToRemove,
    removeRecent,
    refresh: () => refresh(true),
    /** The folder new files go to: the open folder holding the document, else the first. */
    root: primary,
    /** Every folder in the sidebar, in order. */
    roots,
    /** The open folder holding `path` (the innermost, if folders nest). */
    rootOf,
    /** Rename inline if the file's row is on screen; false when it isn't, so the caller can ask some other way. */
    renameInTree(path: string) {
      const row = rowOf(path);
      if (editing || !row || !row.offsetParent || !visible()) return false;
      startRename(path);
      return true;
    },
    renameTo,
    recent: recentFiles,
    visible,
    show: () => setVisible(true),
    /** New file in the sidebar folder (or the open file's folder). */
    newFileHere: () => {
      const dir = primary() ?? (host.currentPath() ? dirName(host.currentPath()!) : null);
      if (!dir) return false;
      if (!roots().length) setFollow(dir);
      setVisible(true);
      void createIn(dir, "file");
      return true;
    },
    toggle: () => setVisible(body.classList.contains("sidebar-hidden")),
  };
}
