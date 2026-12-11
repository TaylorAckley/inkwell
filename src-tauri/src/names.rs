//! File-name rules for files the sidebar creates and renames. Kept here,
//! next to `is_document`, so the frontend and the folder listing agree.

use std::path::PathBuf;

use crate::is_document;

/// `name` with `.md` added unless it already ends in a document extension,
/// so "v1.2" or "Meeting 11.28" become markdown files the sidebar lists.
fn with_document_ext(name: &str) -> String {
    if is_document(name) {
        name.to_owned()
    } else {
        format!("{name}.md")
    }
}

/// The extension of `name` including the dot, if it has one after the first character.
fn extension(name: &str) -> Option<&str> {
    name.rfind('.').filter(|&i| i > 0).map(|i| &name[i..])
}

/// The new name for a renamed file: if `old` was a document and the new name
/// dropped its document extension, put the old extension back.
fn keep_extension(old: &str, new: &str) -> String {
    match extension(old) {
        Some(ext) if is_document(old) && !is_document(new) => format!("{new}{ext}"),
        _ => new.to_owned(),
    }
}

/// `name` if `taken` says it's free, otherwise the first free one of
/// "untitled-2.md", "untitled-3.md"… (files) or "New folder 2"… (folders).
fn next_free_name(name: &str, folder: bool, taken: impl Fn(&str) -> bool) -> String {
    if !taken(name) {
        return name.to_owned();
    }
    let (stem, ext) = match extension(name) {
        Some(ext) if !folder => (&name[..name.len() - ext.len()], ext),
        _ => (name, ""),
    };
    (2..10_000)
        .map(|n| if folder { format!("{stem} {n}") } else { format!("{stem}-{n}{ext}") })
        .find(|candidate| !taken(candidate.as_str()))
        .unwrap_or_else(|| name.to_owned())
}

/// Windows device names, which can't be used as file names even with an extension.
fn reserved(stem: &str) -> bool {
    let s = stem.to_ascii_uppercase();
    let numbered = (s.starts_with("COM") || s.starts_with("LPT")) && s.len() == 4 && matches!(s.as_bytes()[3], b'1'..=b'9');
    numbered || matches!(s.as_str(), "CON" | "PRN" | "AUX" | "NUL")
}

/// A file name for a new document from its first `# Heading` (outside code
/// blocks): emphasis marks dropped, characters Windows doesn't allow turned
/// into spaces, at most 80 characters. "Untitled.md" if there's no usable heading.
fn heading_file_name(text: &str) -> String {
    let mut fenced = false;
    let mut title = "";
    for line in text.lines() {
        let line = line.trim_start();
        if line.starts_with("```") || line.starts_with("~~~") {
            fenced = !fenced;
        } else if let Some(heading) = line.strip_prefix("# ").filter(|_| !fenced) {
            title = heading;
            break;
        }
    }
    // A closing sequence ("# Title #") isn't part of the title.
    let title = title.trim().trim_end_matches('#');
    let safe: String = title
        .chars()
        .filter(|c| !matches!(c, '*' | '`'))
        .map(|c| if c.is_control() || "\\/:*?\"<>|".contains(c) { ' ' } else { c })
        .collect();
    let mut name = safe.split_whitespace().collect::<Vec<_>>().join(" ");
    if let Some((cut, _)) = name.char_indices().nth(80) {
        name.truncate(cut);
    }
    let name = name.trim_end_matches(|c: char| c == '.' || c == ' ');
    if name.is_empty() || reserved(name) {
        return "Untitled.md".into();
    }
    format!("{name}.md")
}

/// The name Save As suggests for a new document.
#[tauri::command]
pub fn suggest_file_name(text: String) -> String {
    heading_file_name(&text)
}

/// The name of the `n`th copy of `name`: "notes copy.md", then "notes copy 2.md".
pub(crate) fn copy_name(name: &str, n: u32) -> String {
    let (stem, ext) = match extension(name) {
        Some(ext) => (&name[..name.len() - ext.len()], ext),
        None => (name, ""),
    };
    if n <= 1 {
        format!("{stem} copy{ext}")
    } else {
        format!("{stem} copy {n}{ext}")
    }
}

/// A name for a new item in `dir` that nothing there uses yet.
#[tauri::command]
pub fn free_name(dir: PathBuf, name: String, folder: bool) -> String {
    next_free_name(&name, folder, |n| dir.join(n).symlink_metadata().is_ok())
}

/// The name to create a file under: `.md` added when it has no document extension.
#[tauri::command]
pub fn document_name(name: String) -> String {
    with_document_ext(&name)
}

/// The name to rename the file `old` to, keeping its extension if the user removed it.
#[tauri::command]
pub fn rename_name(old: String, new: String) -> String {
    keep_extension(&old, &new)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_md_unless_a_document_extension() {
        assert_eq!(with_document_ext("notes"), "notes.md");
        assert_eq!(with_document_ext("v1.2"), "v1.2.md");
        assert_eq!(with_document_ext("Meeting 11.28"), "Meeting 11.28.md");
        assert_eq!(with_document_ext("photo.png"), "photo.png.md");
        for kept in ["a.md", "b.MARKDOWN", "c.mdown", "d.mkd", "e.txt", "f.log", "data.json", "app.ts", ".env"] {
            assert_eq!(with_document_ext(kept), kept);
        }
    }

    /// Names already in a folder (case-insensitive, like Windows).
    fn taken(names: &'static [&'static str]) -> impl Fn(&str) -> bool {
        move |n| names.iter().any(|t| t.eq_ignore_ascii_case(n))
    }

    #[test]
    fn finds_the_next_free_name() {
        assert_eq!(next_free_name("untitled.md", false, taken(&[])), "untitled.md");
        assert_eq!(next_free_name("untitled.md", false, taken(&["Untitled.md"])), "untitled-2.md");
        assert_eq!(next_free_name("untitled.md", false, taken(&["untitled.md", "untitled-2.md"])), "untitled-3.md");
        assert_eq!(next_free_name("New folder", true, taken(&["New folder"])), "New folder 2");
        assert_eq!(next_free_name("New folder", true, taken(&["New folder", "New folder 2"])), "New folder 3");
        // A folder name with a dot isn't split like a file name.
        assert_eq!(next_free_name("v1.2", true, taken(&["v1.2"])), "v1.2 2");
    }

    #[test]
    fn names_a_file_after_the_first_heading() {
        assert_eq!(heading_file_name("# Trip notes\n\nText"), "Trip notes.md");
        assert_eq!(heading_file_name("Intro\n## Sub\n# Main title #\n"), "Main title.md");
        assert_eq!(heading_file_name("# Q&A: plans for 2027?"), "Q&A plans for 2027.md");
        assert_eq!(heading_file_name("# **Bold** and `code`"), "Bold and code.md");
        assert_eq!(heading_file_name("# Ends with dots..."), "Ends with dots.md");
        assert_eq!(heading_file_name("```sh\n# a comment\n```\n# Real"), "Real.md");
        assert_eq!(heading_file_name(&format!("# {}", "x".repeat(200))), format!("{}.md", "x".repeat(80)));
        for none in ["", "No heading", "#hashtag", "# ", "# CON", "# lpt1", "# ???"] {
            assert_eq!(heading_file_name(none), "Untitled.md", "{none:?}");
        }
    }

    #[test]
    fn names_copies() {
        assert_eq!(copy_name("notes.md", 1), "notes copy.md");
        assert_eq!(copy_name("notes.md", 2), "notes copy 2.md");
        assert_eq!(copy_name("v1.2.md", 1), "v1.2 copy.md");
        assert_eq!(copy_name("README", 3), "README copy 3");
        assert_eq!(copy_name(".env", 1), ".env copy");
    }

    #[test]
    fn rename_keeps_a_removed_extension() {
        assert_eq!(keep_extension("notes.md", "plans"), "plans.md");
        assert_eq!(keep_extension("notes.md", "v1.2"), "v1.2.md");
        assert_eq!(keep_extension("app.LOG", "server"), "server.LOG");
        // Changing to another document extension is allowed.
        assert_eq!(keep_extension("notes.md", "notes.txt"), "notes.txt");
        // Files that weren't documents are renamed as typed.
        assert_eq!(keep_extension("photo.png", "cover"), "cover");
        assert_eq!(keep_extension("README", "readme"), "readme");
    }
}
