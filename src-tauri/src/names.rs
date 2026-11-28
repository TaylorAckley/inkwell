//! File-name rules for files the sidebar creates and renames. Kept here,
//! next to `is_document`, so the frontend and the folder listing agree.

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
