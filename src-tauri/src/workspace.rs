//! Folder-wide features: the file list behind quick open, text search across
//! the sidebar's folders, and saving pasted images next to the document.

use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use serde::Serialize;
use tauri::ipc::{InvokeBody, Request};

const MAX_FILES: usize = 20_000;
const MAX_HITS: usize = 1_000;
const MAX_FILE_BYTES: u64 = 4 * 1024 * 1024;
/// Lines longer than this are sent as a window around the match.
const MAX_LINE: usize = 600;

/// The documents under `root` not already in `seen`, skipping the same
/// folders as the sidebar, stopping once `limit` new ones are found. Each is
/// added to `seen` (lowercased, as Windows paths are case-insensitive), so a
/// file already listed under another root doesn't count against `limit`.
/// Symlinked folders aren't followed, so link cycles can't trap the walk.
fn walk(root: &Path, limit: usize, seen: &mut HashSet<String>) -> Vec<PathBuf> {
    let mut out = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(entries) = fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            let Ok(kind) = entry.file_type() else { continue };
            if crate::skipped(&name, kind.is_dir()) {
                continue;
            }
            if kind.is_dir() {
                stack.push(entry.path());
            } else if kind.is_file() && crate::is_document(&name) {
                let path = entry.path();
                if !seen.insert(path.to_string_lossy().to_lowercase()) {
                    continue;
                }
                out.push(path);
                if out.len() >= limit {
                    break;
                }
            }
        }
        if out.len() >= limit {
            break;
        }
    }
    out.sort_by_cached_key(|p| p.to_string_lossy().to_lowercase());
    out
}

/// Every document under any of `roots` (the sidebar's folders), root by
/// root, at most `limit` in all. A file under two roots (one folder inside
/// another) is listed once, under the first.
fn walk_all(roots: &[PathBuf], limit: usize) -> Vec<PathBuf> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for root in roots {
        if out.len() >= limit {
            break;
        }
        out.extend(walk(root, limit - out.len(), &mut seen));
    }
    out
}

#[tauri::command]
pub async fn list_markdown(roots: Vec<PathBuf>) -> Vec<String> {
    tauri::async_runtime::spawn_blocking(move || walk_all(&roots, MAX_FILES).into_iter().map(|p| p.display().to_string()).collect())
        .await
        .unwrap_or_default()
}

#[derive(Serialize)]
pub struct Hit {
    path: String,
    line: usize,
    /// UTF-16 offsets into `text`, matching JavaScript string indexing.
    col: usize,
    len: usize,
    text: String,
    /// UTF-16 offset of `text` within the full line (non-zero for long lines).
    offset: usize,
}

#[derive(Serialize)]
pub struct SearchResult {
    hits: Vec<Hit>,
    files: usize,
    /// Online-only OneDrive files, left unread so searching doesn't download them.
    skipped: usize,
    truncated: bool,
}

/// Lowercase without changing any character's UTF-8 length, so byte offsets
/// found in the folded text are valid in the original.
fn fold(s: &str) -> String {
    s.chars()
        .map(|c| {
            let mut lower = c.to_lowercase();
            match (lower.next(), lower.next()) {
                (Some(l), None) if l.len_utf8() == c.len_utf8() => l,
                _ => c,
            }
        })
        .collect()
}

fn utf16_len(s: &str) -> usize {
    s.encode_utf16().count()
}

fn floor_char(s: &str, mut i: usize) -> usize {
    while !s.is_char_boundary(i) {
        i -= 1;
    }
    i
}

fn ceil_char(s: &str, mut i: usize) -> usize {
    while i < s.len() && !s.is_char_boundary(i) {
        i += 1;
    }
    i
}

/// Bumped by every search, so a superseded search stops early. Searches
/// start it at 1 and up; generation 0 is never superseded (tests use it, as
/// tests running in parallel would supersede each other's searches).
static SEARCH_GEN: AtomicU64 = AtomicU64::new(0);

fn search(roots: &[PathBuf], query: &str, match_case: bool, generation: u64) -> SearchResult {
    let needle = if match_case { query.to_string() } else { fold(query) };
    let mut hits = Vec::new();
    let mut files = 0;
    let mut skipped = 0;
    for path in walk_all(roots, MAX_FILES) {
        if (generation != 0 && SEARCH_GEN.load(Ordering::Relaxed) != generation) || hits.len() >= MAX_HITS {
            return SearchResult { hits, files, skipped, truncated: true };
        }
        let Ok(meta) = fs::metadata(&path) else { continue };
        if crate::online_only(&meta) {
            skipped += 1;
            continue;
        }
        if meta.len() > MAX_FILE_BYTES {
            continue;
        }
        let Ok(bytes) = fs::read(&path) else { continue };
        let (text, _) = crate::decode(&bytes);
        files += 1;
        let path_str = path.display().to_string();
        for (i, line) in text.lines().enumerate() {
            let hay = if match_case { line.to_string() } else { fold(line) };
            let Some(at) = hay.find(&needle) else { continue };
            let end = at + needle.len();
            let (start, stop) = if line.len() > MAX_LINE {
                (floor_char(line, at.saturating_sub(120)), ceil_char(line, (end + 360).min(line.len())))
            } else {
                (0, line.len())
            };
            hits.push(Hit {
                path: path_str.clone(),
                line: i + 1,
                col: utf16_len(&line[start..at]),
                len: utf16_len(&line[at..end]),
                text: line[start..stop].to_string(),
                offset: utf16_len(&line[..start]),
            });
            if hits.len() >= MAX_HITS {
                break;
            }
        }
    }
    let truncated = hits.len() >= MAX_HITS;
    SearchResult { hits, files, skipped, truncated }
}

/// Find `query` in every document under any of `roots` (first match per line).
#[tauri::command]
pub async fn search_folder(roots: Vec<PathBuf>, query: String, match_case: bool) -> SearchResult {
    let generation = SEARCH_GEN.fetch_add(1, Ordering::Relaxed) + 1;
    tauri::async_runtime::spawn_blocking(move || search(&roots, &query, match_case, generation))
        .await
        .unwrap_or(SearchResult { hits: Vec::new(), files: 0, skipped: 0, truncated: false })
}

pub(crate) fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).ok();
            if let Some(b) = hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
                out.push(b);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Save image bytes (the raw request body) as `<x-dir>/assets/<x-name>`,
/// adding a numeric suffix rather than overwriting. Returns the final file name.
#[tauri::command]
pub fn save_image(request: Request<'_>) -> Result<String, String> {
    let InvokeBody::Raw(bytes) = request.body() else {
        return Err("Expected image data".into());
    };
    let header = |key: &str| {
        request
            .headers()
            .get(key)
            .and_then(|v| v.to_str().ok())
            .map(percent_decode)
            .ok_or_else(|| format!("Missing {key}"))
    };
    let dir = PathBuf::from(header("x-dir")?);
    let name = header("x-name")?;
    if name.is_empty() || name.contains(['\\', '/', ':']) || name.starts_with('.') {
        return Err(format!("Invalid image name: {name}"));
    }

    let assets = dir.join("assets");
    fs::create_dir_all(&assets).map_err(|e| format!("Could not create {}: {e}", assets.display()))?;
    let (stem, ext) = name.rsplit_once('.').unwrap_or((name.as_str(), "png"));
    for n in 0..1000 {
        let candidate = if n == 0 { format!("{stem}.{ext}") } else { format!("{stem}-{n}.{ext}") };
        let path = assets.join(&candidate);
        match OpenOptions::new().write(true).create_new(true).open(&path) {
            Ok(mut file) => {
                return file
                    .write_all(bytes)
                    .map(|_| candidate)
                    .map_err(|e| format!("Could not save {}: {e}", path.display()));
            }
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(format!("Could not save {}: {e}", path.display())),
        }
    }
    Err("Too many images with the same name".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fold_keeps_byte_offsets() {
        let s = "Straße İstanbul ÅNGSTRÖM";
        assert_eq!(fold(s).len(), s.len());
        assert!(fold(s).contains("ångström"));
    }

    #[test]
    fn decodes_percent_escapes() {
        assert_eq!(percent_decode("C%3A%5CUsers%5Cme%20too"), "C:\\Users\\me too");
        assert_eq!(percent_decode("caf%C3%A9"), "café");
        assert_eq!(percent_decode("100%"), "100%");
    }

    #[test]
    fn searches_folder() {
        let dir = std::env::temp_dir().join(format!("inkwell-search-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir); // left over from a failed run
        fs::create_dir_all(dir.join("sub")).unwrap();
        fs::create_dir_all(dir.join("node_modules")).unwrap();
        fs::write(dir.join("a.md"), "# Title\nfind the Needle here\n").unwrap();
        fs::write(dir.join("sub").join("b.md"), "no match\nneedle again\n").unwrap();
        fs::write(dir.join("node_modules").join("c.md"), "needle\n").unwrap();
        fs::write(dir.join("d.png"), "needle\n").unwrap();
        // Logs are searched too, even when they aren't UTF-8.
        fs::write(dir.join("e.log"), b"caf\xE9 needle\n").unwrap();

        let r = search(std::slice::from_ref(&dir), "needle", false, 0);
        assert_eq!(r.hits.len(), 3);
        assert_eq!(r.skipped, 0);
        assert_eq!((r.hits[0].line, r.hits[0].col, r.hits[0].len), (2, 9, 6));
        assert_eq!((r.hits[1].line, r.hits[1].col), (1, 5));
        assert_eq!(r.hits[2].line, 2);
        let r = search(std::slice::from_ref(&dir), "needle", true, 0);
        assert_eq!(r.hits.len(), 2);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn lists_and_searches_several_roots() {
        let base = std::env::temp_dir().join(format!("inkwell-roots-{}", std::process::id()));
        let _ = fs::remove_dir_all(&base); // left over from a failed run
        let (one, two) = (base.join("one"), base.join("two"));
        fs::create_dir_all(one.join("inner")).unwrap();
        fs::create_dir_all(&two).unwrap();
        fs::write(one.join("a.md"), "needle\n").unwrap();
        fs::write(one.join("inner").join("b.md"), "needle\n").unwrap();
        fs::write(two.join("c.md"), "needle\n").unwrap();

        // Roots stay in the order given; a root inside another adds no duplicates,
        // even when it's spelled in different case.
        let inner = PathBuf::from(one.join("inner").to_string_lossy().to_uppercase());
        let files = walk_all(&[two.clone(), one.clone(), inner], MAX_FILES);
        let names: Vec<_> = files.iter().map(|p| p.file_name().unwrap().to_string_lossy().into_owned()).collect();
        assert_eq!(names, ["c.md", "a.md", "b.md"]);

        let r = search(&[one.clone(), two.clone(), one.join("inner")], "needle", false, 0);
        assert_eq!(r.hits.len(), 3);
        assert_eq!(r.files, 3);
        assert!(r.hits[2].path.ends_with("c.md"));

        // A root that's gone is skipped, not an error.
        assert_eq!(walk_all(&[base.join("missing"), two.clone()], MAX_FILES).len(), 1);
        assert!(walk_all(&[], MAX_FILES).is_empty());

        assert_eq!(walk_all(&[one.clone(), two.clone()], 2).len(), 2);

        // Files already listed under an earlier root don't use up the limit.
        // The walk reaches three/z (the duplicate) before three/a, so if the
        // duplicate counted, a limit of 2 would stop before d.md.
        let three = base.join("three");
        fs::create_dir_all(three.join("a")).unwrap();
        fs::create_dir_all(three.join("z")).unwrap();
        fs::write(three.join("a").join("d.md"), "").unwrap();
        fs::write(three.join("z").join("c.md"), "").unwrap();
        let files = walk_all(&[three.join("z"), three.clone()], 2);
        let names: Vec<_> = files.iter().map(|p| p.file_name().unwrap().to_string_lossy().into_owned()).collect();
        assert_eq!(names, ["c.md", "d.md"]);
        fs::remove_dir_all(&base).unwrap();
    }
}
