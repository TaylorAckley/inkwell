// Source code, config and data files: editor-only like plain text, with line
// numbers, no wrapping, and syntax highlighting loaded on demand from
// @codemirror/language-data. CSV and TSV get each column in its own color.

import { LanguageDescription, bracketMatching, indentOnInput, syntaxHighlighting } from "@codemirror/language";
import { languages } from "@codemirror/language-data";
import { closeBrackets, closeBracketsKeymap } from "@codemirror/autocomplete";
import { RangeSetBuilder } from "@codemirror/state";
import { Decoration, EditorView, ViewPlugin, keymap, lineNumbers, type DecorationSet, type ViewUpdate } from "@codemirror/view";
import { markdownHighlight } from "./editor-theme";

/** Extensions that open as code. Keep in step with `is_document` in src-tauri/src/main.rs. */
export const CODE_EXTENSIONS = [
  // Web
  "js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "vue", "svelte", "astro",
  "html", "htm", "css", "scss", "sass", "less", "graphql", "gql",
  // Data and config
  "json", "jsonc", "json5", "webmanifest", "xml", "svg", "yaml", "yml", "toml", "ini", "cfg", "conf", "properties", "env",
  // Scripts
  "py", "pyw", "ps1", "psm1", "psd1", "sh", "bash", "zsh", "bat", "cmd", "sql",
  // Other languages
  "rs", "go", "java", "kt", "cs", "rb", "php", "lua", "swift", "c", "h", "cpp", "hpp", "diff", "patch",
];
export const DATA_EXTENSIONS = ["csv", "tsv"];

/** Extensionless or dot-named files that open as code. */
const CODE_NAMES = new Set([
  "dockerfile", "makefile", ".gitignore", ".gitattributes", ".dockerignore", ".editorconfig",
  ".npmrc", ".nvmrc", ".prettierrc", ".eslintrc", ".babelrc",
]);

const CODE_SET = new Set(CODE_EXTENSIONS);

const baseName = (path: string) => path.split(/[\\/]/).pop()!.toLowerCase();
const extOf = (name: string) => /\.([^.]+)$/.exec(name)?.[1] ?? "";

/** .env, .env.local, .env.production, prod.env… */
const isEnvFile = (name: string) => /^\.env(\..+)?$/.test(name) || name.endsWith(".env");

export function isCodePath(path: string): boolean {
  const name = baseName(path);
  return isEnvFile(name) || CODE_NAMES.has(name) || CODE_SET.has(extOf(name));
}

export function isDataPath(path: string): boolean {
  return DATA_EXTENSIONS.includes(extOf(baseName(path)));
}

/** language-data names for extensions it doesn't map, or maps to something else. */
const ALIASES: Record<string, string> = {
  env: "Properties files",
  cfg: "Properties files",
  conf: "Properties files",
  editorconfig: "Properties files",
  npmrc: "Properties files",
  gitattributes: "Properties files",
  jsonc: "JSON",
  json5: "JSON",
  webmanifest: "JSON",
  prettierrc: "JSON",
  eslintrc: "JSON",
  babelrc: "JSON",
  svelte: "HTML",
  astro: "HTML",
  zsh: "Shell",
};

const byName = (name: string) => languages.find((l) => l.name === name) ?? null;

function languageFor(path: string | null): LanguageDescription | null {
  if (!path) return null;
  const name = baseName(path);
  if (isEnvFile(name)) return byName("Properties files");
  const alias = ALIASES[extOf(name)] ?? ALIASES[name.replace(/^\./, "")];
  if (alias) return byName(alias);
  return LanguageDescription.matchFilename(languages, name);
}

/** What the status bar calls a code file: its language, or "Code". */
export function codeLabel(path: string | null): string {
  if (path && isEnvFile(baseName(path))) return "Environment";
  return languageFor(path)?.name ?? "Code";
}

const fullWidth = EditorView.editorAttributes.of({ class: "cm-log" });

/**
 * Editor extensions for a code file. The language loads asynchronously the
 * first time; `onLoaded` is called then so the caller can reconfigure.
 */
export function codeExtensions(path: string | null, onLoaded: () => void) {
  const lang = languageFor(path);
  if (lang && !lang.support) void lang.load().then(onLoaded, () => {});
  return [
    lineNumbers(),
    fullWidth,
    lang?.support ?? [],
    syntaxHighlighting(markdownHighlight),
    bracketMatching(),
    indentOnInput(),
    closeBrackets(),
    keymap.of(closeBracketsKeymap),
  ];
}

// ---------------------------------------------------------------------------
// CSV / TSV

const COLUMN_COLORS = 6;
const columnMarks = Array.from({ length: COLUMN_COLORS }, (_, i) => Decoration.mark({ class: `csv-c${i}` }));
const headerLine = Decoration.line({ class: "csv-header" });

/** Field boundaries in one line, honoring double-quoted fields. Quotes spanning lines aren't tracked. */
function fields(text: string, delim: string): [number, number][] {
  const out: [number, number][] = [];
  let start = 0;
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (ch === '"') quoted = !quoted;
    else if (ch === delim && !quoted) {
      out.push([start, i]);
      start = i + 1;
    }
  }
  out.push([start, text.length]);
  return out;
}

function columnHighlight(delim: string) {
  const build = (view: EditorView): DecorationSet => {
    const b = new RangeSetBuilder<Decoration>();
    // A long line can span several visible ranges; decorate it once, or the
    // builder gets positions out of order and throws.
    let done = 0;
    for (const { from, to } of view.visibleRanges) {
      for (let pos = from; pos <= to; ) {
        const line = view.state.doc.lineAt(pos);
        pos = line.to + 1;
        if (line.number <= done) continue;
        done = line.number;
        if (line.number === 1) b.add(line.from, line.from, headerLine);
        fields(line.text, delim).forEach(([s, e], i) => {
          if (e > s) b.add(line.from + s, line.from + e, columnMarks[i % COLUMN_COLORS]);
        });
      }
    }
    return b.finish();
  };
  return ViewPlugin.fromClass(
    class {
      decorations: DecorationSet;
      constructor(view: EditorView) {
        this.decorations = build(view);
      }
      update(u: ViewUpdate) {
        if (u.docChanged || u.viewportChanged) this.decorations = build(u.view);
      }
    },
    { decorations: (v) => v.decorations },
  );
}

export function dataExtensions(path: string | null) {
  const delim = path && extOf(baseName(path)) === "tsv" ? "\t" : ",";
  return [lineNumbers(), fullWidth, columnHighlight(delim)];
}
