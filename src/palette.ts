// A command-palette style picker: a text box over a filtered list. Used for
// quick open (Ctrl+P), and as a one-line prompt (rename a file). Keyboard:
// arrows to move, Enter to pick, Esc to close.

export type PaletteItem = {
  label: string;
  detail?: string;
  /** Indices into `label` / `detail` to highlight as matched. */
  labelMarks?: number[];
  detailMarks?: number[];
  /** Always shown, after the other items, however many there are (e.g. "Create …"). */
  sticky?: boolean;
  /** Tells apart rows that can read the same (a file's full path). Without it, the label and detail do. */
  id?: string;
  run: () => unknown;
};

/** `update` rebuilds the rows for the same query, keeping the selection if the user moved it. */
export type Palette = { update(): void; close(): void };

const MAX_ROWS = 80;
let current: Palette | null = null;

/**
 * Subsequence match of `query` in `text`, scored so that consecutive
 * characters and matches at the start of words rank higher. Null when
 * `query` isn't a subsequence of `text`.
 */
export function fuzzy(query: string, text: string): { score: number; indices: number[] } | null {
  const q = query.toLowerCase().replace(/\s+/g, "");
  if (!q) return { score: 0, indices: [] };
  const t = text.toLowerCase();
  const indices: number[] = [];
  let score = 0;
  let from = 0;
  for (const ch of q) {
    // Prefer the next word start containing this character, if it comes before
    // the next plain occurrence would leave the rest unmatched.
    let i = t.indexOf(ch, from);
    if (i < 0) return null;
    for (let j = i; j < t.length; j++) {
      if (t[j] === ch && (j === 0 || /[\\/\-_. ]/.test(t[j - 1]))) {
        if (j === i || isSubsequence(q.slice(indices.length + 1), t, j + 1)) i = j;
        break;
      }
    }
    const prev = indices[indices.length - 1];
    if (prev !== undefined && i === prev + 1) score += 6;
    if (i === 0 || /[\\/\-_. ]/.test(t[i - 1])) score += 8;
    score -= Math.min(i - from, 12) * 0.3;
    indices.push(i);
    from = i + 1;
  }
  return { score: score - t.length * 0.02, indices };
}

function isSubsequence(q: string, t: string, from: number) {
  for (const ch of q) {
    from = t.indexOf(ch, from);
    if (from < 0) return false;
    from++;
  }
  return true;
}

function sameItem(a: PaletteItem, b: PaletteItem) {
  return a.id === b.id && (a.id !== undefined || (a.label === b.label && a.detail === b.detail));
}

function marked(text: string, marks: number[] | undefined) {
  const span = document.createElement("span");
  if (!marks?.length) {
    span.textContent = text;
    return span;
  }
  const set = new Set(marks);
  let run = "";
  let inMark = false;
  const flush = () => {
    if (!run) return;
    span.append(inMark ? Object.assign(document.createElement("mark"), { textContent: run }) : run);
    run = "";
  };
  for (let i = 0; i < text.length; i++) {
    const m = set.has(i);
    if (m !== inMark) {
      flush();
      inMark = m;
    }
    run += text[i];
  }
  flush();
  return span;
}

export function openPalette(opts: {
  placeholder: string;
  /** Shown when nothing matches. */
  empty: string | ((query: string) => string);
  items: (query: string) => PaletteItem[];
  /** Text to start with. `selectStem` selects it up to the extension (for a file name); otherwise the cursor goes to the end. */
  initial?: string;
  selectStem?: boolean;
}): Palette {
  current?.close();
  const restoreFocus = document.activeElement;
  const backdrop = Object.assign(document.createElement("div"), { className: "palette-backdrop" });
  const box = Object.assign(document.createElement("div"), { className: "palette" });
  box.setAttribute("role", "dialog");
  const input = Object.assign(document.createElement("input"), { placeholder: opts.placeholder, spellcheck: false });
  input.setAttribute("role", "combobox");
  const list = Object.assign(document.createElement("div"), { className: "pl-list" });
  list.setAttribute("role", "listbox");
  box.append(input, list);
  document.body.append(backdrop, box);

  let items: PaletteItem[] = [];
  let selected = 0;
  /** The user picked the selected row with the arrows or mouse, since last typing. */
  let moved = false;

  function select(i: number) {
    const rows = list.children;
    rows[selected]?.classList.remove("selected");
    selected = Math.max(0, Math.min(items.length - 1, i));
    const row = rows[selected] as HTMLElement | undefined;
    row?.classList.add("selected");
    row?.scrollIntoView({ block: "nearest" });
  }

  /** Select a row because the user went there, even if that's back to the first. */
  function move(i: number) {
    moved = true;
    select(i);
  }

  function update(keep = false) {
    const before = keep && moved ? items[selected] : undefined;
    const all = opts.items(input.value);
    const sticky = all.filter((item) => item.sticky);
    items = [...all.filter((item) => !item.sticky).slice(0, MAX_ROWS - sticky.length), ...sticky];
    selected = 0;
    if (items.length === 0) {
      const empty = typeof opts.empty === "string" ? opts.empty : opts.empty(input.value);
      list.replaceChildren(Object.assign(document.createElement("div"), { className: "pl-empty", textContent: empty }));
      return;
    }
    list.replaceChildren(
      ...items.map((item, i) => {
        const row = document.createElement("div");
        row.className = "pl-item";
        row.setAttribute("role", "option");
        const label = marked(item.label, item.labelMarks);
        label.className = "pl-label";
        row.append(label);
        if (item.detail) {
          const detail = marked(item.detail, item.detailMarks);
          detail.className = "pl-detail";
          row.append(detail);
        }
        row.addEventListener("pointermove", () => selected !== i && move(i));
        row.addEventListener("click", () => pick(i));
        return row;
      }),
    );
    const kept = before ? items.findIndex((item) => sameItem(item, before)) : -1;
    moved = kept >= 0;
    select(Math.max(0, kept));
  }

  function close(refocus = true) {
    if (current !== palette) return;
    current = null;
    backdrop.remove();
    box.remove();
    if (refocus && restoreFocus instanceof HTMLElement) restoreFocus.focus({ preventScroll: true });
  }

  function pick(i: number) {
    const item = items[i];
    if (!item) return;
    close();
    void item.run();
  }

  input.addEventListener("input", () => update());
  input.addEventListener("keydown", (e) => {
    e.stopPropagation();
    if (e.key === "ArrowDown") move(selected + 1);
    else if (e.key === "ArrowUp") move(selected - 1);
    else if (e.key === "PageDown") move(selected + 10);
    else if (e.key === "PageUp") move(selected - 10);
    else if (e.key === "Enter") pick(selected);
    else if (e.key === "Escape") close();
    else return;
    e.preventDefault();
  });
  backdrop.addEventListener("pointerdown", () => close());

  const palette: Palette = { update: () => update(true), close: () => close() };
  current = palette;
  const initial = opts.initial ?? "";
  input.value = initial;
  update();
  input.focus();
  const dot = opts.selectStem ? initial.lastIndexOf(".") : -1;
  if (opts.selectStem) input.setSelectionRange(0, dot > 0 ? dot : initial.length);
  else input.setSelectionRange(initial.length, initial.length);
  return palette;
}
