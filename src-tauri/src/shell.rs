//! File operations and hand-offs to other programs: Explorer, terminals, editors.

use std::fs;
use std::io::{ErrorKind, Write};
use std::path::{Path, PathBuf};
use std::process::Command;

use serde::Serialize;

#[cfg(windows)]
use std::os::windows::process::CommandExt;

#[cfg(windows)]
const CREATE_NEW_CONSOLE: u32 = 0x0000_0010;

fn err(action: &str, path: &Path, e: impl std::fmt::Display) -> String {
    format!("Could not {action} {}: {e}", path.display())
}

/// "file", "dir", or None when nothing is at `path`.
#[tauri::command]
pub fn path_kind(path: PathBuf) -> Option<&'static str> {
    fs::metadata(path).ok().map(|m| if m.is_dir() { "dir" } else { "file" })
}

/// Create a new file, failing if anything is already there. `contents` is
/// its starting text (a heading, for a new document).
#[tauri::command]
pub async fn create_file(path: PathBuf, contents: Option<String>) -> Result<(), String> {
    write_new(&path, contents.unwrap_or_default().as_bytes()).map_err(|e| err("create", &path, e))
}

/// Create `path` with `contents`, making its folders as needed, unless a
/// file is already there (which is left alone). True if it was created.
#[tauri::command]
pub async fn ensure_file(path: PathBuf, contents: String) -> Result<bool, String> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| err("create", dir, e))?;
    }
    match write_new(&path, contents.as_bytes()) {
        Ok(()) => Ok(true),
        Err(e) if e.kind() == ErrorKind::AlreadyExists => Ok(false),
        Err(e) => Err(err("create", &path, e)),
    }
}

/// Write a file that must not exist yet. If writing fails once it's been
/// created, it's removed again, so no empty or partial file is left behind.
fn write_new(path: &Path, contents: &[u8]) -> std::io::Result<()> {
    let mut file = fs::OpenOptions::new().write(true).create_new(true).open(path)?;
    let written = file.write_all(contents);
    drop(file); // Windows can't remove a file that's still open
    if written.is_err() {
        let _ = fs::remove_file(path);
    }
    written
}

/// Copy a file next to itself as "name copy.md" (then "name copy 2.md"…),
/// never overwriting anything. Returns the new path.
#[tauri::command]
pub async fn copy_file(from: PathBuf) -> Result<String, String> {
    let dir = from.parent().ok_or_else(|| err("copy", &from, "it has no folder"))?;
    let name = from.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let mut source = fs::File::open(&from).map_err(|e| err("copy", &from, e))?;
    for n in 1..1000 {
        let to = dir.join(crate::names::copy_name(&name, n));
        match fs::OpenOptions::new().write(true).create_new(true).open(&to) {
            Ok(mut dest) => {
                let copied = std::io::copy(&mut source, &mut dest);
                drop(dest);
                return match copied {
                    Ok(_) => Ok(to.display().to_string()),
                    Err(e) => {
                        let _ = fs::remove_file(&to);
                        Err(err("copy", &from, e))
                    }
                };
            }
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(err("copy", &from, e)),
        }
    }
    Err(err("copy", &from, "there are too many copies already"))
}

#[tauri::command]
pub async fn create_dir(path: PathBuf) -> Result<(), String> {
    fs::create_dir(&path).map_err(|e| err("create", &path, e))
}

#[tauri::command]
pub async fn rename_path(from: PathBuf, to: PathBuf) -> Result<(), String> {
    // Allow case-only renames (same file on Windows); refuse to clobber anything else.
    let case_only = from.to_string_lossy().eq_ignore_ascii_case(&to.to_string_lossy());
    if to.exists() && !case_only {
        return Err(format!("{} already exists", to.display()));
    }
    match fs::rename(&from, &to) {
        // Another drive (dragging between sidebar folders on different drives): copy, then delete.
        Err(e) if e.kind() == ErrorKind::CrossesDevices => move_across(&from, &to).map_err(|e| err("move", &from, e)),
        r => r.map_err(|e| err("rename", &from, e)),
    }
}

/// Move `from` to `to` on another drive by copying it, then deleting the
/// original. `to` must not exist. If the copy fails partway, the partial copy
/// is removed and the original is left alone. Links (symlinks, junctions) are
/// refused, not copied: copying one would turn a linked note into a separate
/// file, and making links on Windows needs Developer Mode or admin rights.
fn move_across(from: &Path, to: &Path) -> std::io::Result<()> {
    let meta = fs::symlink_metadata(from)?;
    if meta.file_type().is_symlink() {
        return Err(link_error(from));
    }
    if meta.is_dir() {
        fs::create_dir(to)?; // fails if `to` exists; from here on, `to` is ours to clean up
        if let Err(e) = copy_into(from, to) {
            let _ = fs::remove_dir_all(to);
            return Err(e);
        }
        fs::remove_dir_all(from)
    } else {
        copy_new(from, to)?;
        fs::remove_file(from)
    }
}

fn link_error(path: &Path) -> std::io::Error {
    std::io::Error::other(format!("{} is a link, which can't be moved to another drive", path.display()))
}

/// Copy the file `from` to `to`, which this creates (failing if anything is
/// there, rather than overwriting it), keeping its permissions and modified
/// time. If the copy fails, the new file is removed.
fn copy_new(from: &Path, to: &Path) -> std::io::Result<()> {
    let mut src = fs::File::open(from)?;
    let meta = src.metadata()?;
    let mut dst = fs::OpenOptions::new().write(true).create_new(true).open(to)?;
    let copied = std::io::copy(&mut src, &mut dst)
        .and_then(|_| dst.set_permissions(meta.permissions()))
        .and_then(|_| meta.modified().and_then(|t| dst.set_modified(t)))
        .and_then(|_| dst.sync_all());
    if copied.is_err() {
        drop(dst);
        let _ = fs::remove_file(to);
    }
    copied
}

/// Copy everything in the folder `from` into the empty folder `to`. Links
/// inside fail the copy (see `move_across`), which also means a link cycle can't loop.
fn copy_into(from: &Path, to: &Path) -> std::io::Result<()> {
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let target = to.join(entry.file_name());
        let kind = entry.file_type()?;
        if kind.is_symlink() {
            return Err(link_error(&entry.path()));
        } else if kind.is_dir() {
            fs::create_dir(&target)?;
            copy_into(&entry.path(), &target)?;
        } else {
            copy_new(&entry.path(), &target)?;
        }
    }
    Ok(())
}

/// Move to the Recycle Bin rather than deleting outright.
#[tauri::command]
pub async fn trash_path(path: PathBuf) -> Result<(), String> {
    trash::delete(&path).map_err(|e| err("delete", &path, e))
}

/// Programs and scripts, which "open with the default app" would run.
fn runnable(path: &Path) -> bool {
    const RUNNABLE: &[&str] = &[
        "exe", "com", "bat", "cmd", "msi", "msc", "ps1", "vbs", "vbe", "js", "jse", "wsf", "wsh", "hta", "scr", "pif", "cpl", "lnk",
        "reg", "jar", "appref-ms", "py", "pyw", "pyc", "pyo", "pyz", "psm1", "msp", "application",
    ];
    let ext = path.extension().map(|e| e.to_string_lossy().to_ascii_lowercase()).unwrap_or_default();
    RUNNABLE.contains(&ext.as_str())
}

/// Open a non-document file in its default app. Programs and scripts are
/// refused, so a click in the file tree can't run anything.
#[tauri::command]
pub fn open_default(path: PathBuf) -> Result<(), String> {
    if runnable(&path) {
        return Err(format!("{} is a program or script, so Inkwell won't run it. Use Reveal in File Explorer instead.", path.display()));
    }
    tauri_plugin_opener::open_path(&path, None::<&str>).map_err(|e| err("open", &path, e))
}

/// Undo a delete: put back the item most recently sent to the Recycle Bin from `path`.
#[tauri::command]
pub async fn restore_path(path: PathBuf) -> Result<(), String> {
    #[cfg(windows)]
    {
        let wanted = path.to_string_lossy().to_lowercase();
        let item = trash::os_limited::list()
            .map_err(|e| err("restore", &path, e))?
            .into_iter()
            .filter(|item| item.original_path().to_string_lossy().to_lowercase() == wanted)
            .max_by_key(|item| item.time_deleted)
            .ok_or_else(|| format!("{} is no longer in the Recycle Bin", path.display()))?;
        trash::os_limited::restore_all([item]).map_err(|e| err("restore", &path, e))
    }
    #[cfg(not(windows))]
    {
        let _ = path;
        Err("Not supported on this platform".into())
    }
}

#[tauri::command]
pub fn reveal_path(path: PathBuf) -> Result<(), String> {
    #[cfg(windows)]
    {
        // explorer needs `/select,"C:\path"` verbatim; normal argument quoting breaks it.
        Command::new("explorer.exe")
            .raw_arg(format!("/select,\"{}\"", path.display()))
            .spawn()
            .map(|_| ())
            .map_err(|e| err("reveal", &path, e))
    }
    #[cfg(not(windows))]
    {
        let _ = path;
        Err("Not supported on this platform".into())
    }
}

/// Open a terminal in `dir`: Windows Terminal if present, otherwise PowerShell.
#[tauri::command]
pub fn open_terminal(dir: PathBuf) -> Result<(), String> {
    let wt = Command::new("wt.exe").arg("-d").arg(&dir).spawn();
    if wt.is_ok() {
        return Ok(());
    }
    let mut ps = Command::new("powershell.exe");
    ps.arg("-NoExit").current_dir(&dir);
    #[cfg(windows)]
    ps.creation_flags(CREATE_NEW_CONSOLE);
    ps.spawn().map(|_| ()).map_err(|e| err("open a terminal in", &dir, e))
}

#[derive(Serialize, Clone)]
pub struct Editor {
    pub name: &'static str,
    pub exe: PathBuf,
}

fn known_editors() -> Vec<Editor> {
    let local = std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_default();
    let programs = std::env::var_os("ProgramFiles").map(PathBuf::from).unwrap_or_else(|| "C:\\Program Files".into());
    [
        ("VS Code", local.join("Programs\\Microsoft VS Code\\Code.exe")),
        ("VS Code", programs.join("Microsoft VS Code\\Code.exe")),
        ("Cursor", local.join("Programs\\cursor\\Cursor.exe")),
        ("Zed", local.join("Programs\\Zed\\Zed.exe")),
        ("Notepad++", programs.join("Notepad++\\notepad++.exe")),
    ]
    .into_iter()
    .filter(|(_, exe)| exe.is_file())
    .fold(Vec::new(), |mut out, (name, exe)| {
        if !out.iter().any(|e: &Editor| e.name == name) {
            out.push(Editor { name, exe });
        }
        out
    })
}

#[tauri::command]
pub fn find_editors() -> Vec<Editor> {
    known_editors()
}

/// Launch one of the detected editors by name. Only detected executables can
/// be started, so this can't be used to run arbitrary programs.
#[tauri::command]
pub fn open_in_editor(name: String, path: PathBuf) -> Result<(), String> {
    let editor = known_editors()
        .into_iter()
        .find(|e| e.name == name)
        .ok_or_else(|| format!("{name} is not installed"))?;
    Command::new(&editor.exe)
        .arg(&path)
        .spawn()
        .map(|_| ())
        .map_err(|e| err(&format!("open in {name}"), &path, e))
}

#[cfg(test)]
mod tests {
    use super::{copy_new, move_across, runnable};
    use std::fs;
    use std::path::Path;

    #[test]
    fn moves_folders_by_copying() {
        let dir = std::env::temp_dir().join(format!("inkwell-move-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir); // left over from a failed run
        fs::create_dir_all(dir.join("a").join("sub")).unwrap();
        fs::write(dir.join("a").join("one.md"), "one").unwrap();
        fs::write(dir.join("a").join("sub").join("two.md"), "two").unwrap();
        fs::write(dir.join("loose.md"), "loose").unwrap();

        move_across(&dir.join("a"), &dir.join("b")).unwrap();
        assert!(!dir.join("a").exists());
        assert_eq!(fs::read_to_string(dir.join("b").join("one.md")).unwrap(), "one");
        assert_eq!(fs::read_to_string(dir.join("b").join("sub").join("two.md")).unwrap(), "two");

        move_across(&dir.join("loose.md"), &dir.join("b").join("loose.md")).unwrap();
        assert!(!dir.join("loose.md").exists());
        assert_eq!(fs::read_to_string(dir.join("b").join("loose.md")).unwrap(), "loose");

        // Moving onto something that exists fails, and leaves both alone.
        fs::create_dir_all(dir.join("c")).unwrap();
        fs::write(dir.join("c").join("keep.md"), "keep").unwrap();
        assert!(move_across(&dir.join("b"), &dir.join("c")).is_err());
        assert!(dir.join("b").join("one.md").exists());
        assert!(dir.join("c").join("keep.md").exists());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn copies_files_without_overwriting() {
        let dir = std::env::temp_dir().join(format!("inkwell-copy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir); // left over from a failed run
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("a.md"), "new").unwrap();
        fs::write(dir.join("b.md"), "old").unwrap();
        // Something already at the destination is left alone, not overwritten or removed.
        assert_eq!(copy_new(&dir.join("a.md"), &dir.join("b.md")).unwrap_err().kind(), std::io::ErrorKind::AlreadyExists);
        assert_eq!(fs::read_to_string(dir.join("b.md")).unwrap(), "old");
        // The copy keeps the contents and the modified time.
        copy_new(&dir.join("a.md"), &dir.join("c.md")).unwrap();
        assert_eq!(fs::read_to_string(dir.join("c.md")).unwrap(), "new");
        let modified = |p: &str| fs::metadata(dir.join(p)).unwrap().modified().unwrap();
        assert_eq!(modified("a.md"), modified("c.md"));
        fs::remove_dir_all(&dir).unwrap();
    }

    /// Links are refused, leaving the source untouched. Making a symlink needs
    /// Developer Mode or admin rights on Windows, so this skips where it can't.
    #[test]
    fn refuses_to_move_links() {
        let dir = std::env::temp_dir().join(format!("inkwell-link-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir); // left over from a failed run
        fs::create_dir_all(dir.join("folder")).unwrap();
        fs::write(dir.join("note.md"), "note").unwrap();
        #[cfg(windows)]
        let linked = std::os::windows::fs::symlink_file(dir.join("note.md"), dir.join("folder").join("link.md"));
        #[cfg(not(windows))]
        let linked = std::os::unix::fs::symlink(dir.join("note.md"), dir.join("folder").join("link.md"));
        if linked.is_ok() {
            // A link inside a folder: the folder stays where it was, link and all.
            assert!(move_across(&dir.join("folder"), &dir.join("moved")).is_err());
            assert!(!dir.join("moved").exists());
            assert!(fs::symlink_metadata(dir.join("folder").join("link.md")).unwrap().file_type().is_symlink());
            // The link itself.
            assert!(move_across(&dir.join("folder").join("link.md"), &dir.join("link.md")).is_err());
            assert!(!dir.join("link.md").exists());
        }
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn refuses_programs_and_scripts() {
        for name in ["setup.exe", "run.BAT", "x.ps1", "Link.lnk", "tool.py", "app.pyw"] {
            assert!(runnable(Path::new(name)), "{name}");
        }
        for name in ["photo.png", "report.pdf", "data.json", "README"] {
            assert!(!runnable(Path::new(name)), "{name}");
        }
    }
}
