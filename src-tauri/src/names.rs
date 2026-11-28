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
        .find(|candidate| !taken(candidate))
        .unwrap_or_else(|| name.to_owned())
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
        assert_eq!(with_document_ext("data.json"), "data.json.md");
        for kept in ["a.md", "b.MARKDOWN", "c.mdown", "d.mkd", "e.txt", "f.log"] {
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
