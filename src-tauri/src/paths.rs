//! Paths pasted into quick open: what the text points at, and which line.

use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};

use serde::Serialize;

use crate::workspace::percent_decode;

#[derive(Serialize, Debug, PartialEq, Clone, Copy)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    File,
    Dir,
    Missing,
    /// Not looked at: on a network share (before Enter), or access was denied.
    Unchecked,
}

#[derive(Serialize, Debug, PartialEq)]
pub struct Target {
    path: String,
    kind: Kind,
    /// 1-based, as editors and compilers print them.
    line: Option<usize>,
    col: Option<usize>,
}

type Position = (Option<usize>, Option<usize>);

/// `text` without the quotes around it. A position may follow the closing quote (`"a b.md":42`).
fn unquote(text: &str) -> String {
    let text = text.trim();
    for quote in ['"', '\''] {
        if let Some(rest) = text.strip_prefix(quote) {
            return match rest.rfind(quote) {
                Some(end) => format!("{}{}", &rest[..end], &rest[end + 1..]),
                None => rest.to_owned(),
            };
        }
    }
    text.to_owned()
}

/// Digits at the start of `s`, and what follows them.
fn leading_number(s: &str) -> Option<(usize, &str)> {
    let end = s.find(|c: char| !c.is_ascii_digit()).unwrap_or(s.len());
    Some((s[..end].parse().ok()?, &s[end..]))
}

/// The position in "L42", "L42C7" or "L42-L50" (the start of the range).
fn fragment_position(fragment: &str) -> Option<Position> {
    let (line, rest) = leading_number(fragment.strip_prefix(['L', 'l'])?)?;
    let (col, rest) = match rest.strip_prefix(['C', 'c']) {
        Some(rest) => leading_number(rest).map(|(col, rest)| (Some(col), rest))?,
        None => (None, rest),
    };
    (rest.is_empty() || rest.starts_with('-')).then_some((Some(line), col))
}

/// Split a trailing ":42", ":42:7" or "#L42" off a path.
fn split_position(text: &str) -> (&str, Position) {
    if let Some((path, fragment)) = text.rsplit_once('#') {
        if let Some(position) = fragment_position(fragment) {
            return (path, position);
        }
    }
    fn number(s: &str) -> Option<(&str, usize)> {
        let (head, digits) = s.rsplit_once(':')?;
        if head.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        Some((head, digits.parse().ok()?))
    }
    // Compilers and grep print "file:42:" before their message.
    match number(text.trim_end_matches(':')) {
        Some((head, last)) => match number(head) {
            Some((path, line)) => (path, (Some(line), Some(last))),
            None => (head, (Some(last), None)),
        },
        None => (text, (None, None)),
    }
}

/// The path in a file:// link, keeping a "#L42" fragment and dropping any other.
fn from_file_url(text: &str) -> Option<String> {
    let rest = text.get(..5).filter(|p| p.eq_ignore_ascii_case("file:")).map(|_| &text[5..])?;
    let (path, fragment) = rest.split_once('#').unwrap_or((rest, ""));
    let path = percent_decode(path.split('?').next().unwrap_or(path));
    let path = match path.strip_prefix("//") {
        Some(after) => match after.strip_prefix("localhost/").or_else(|| after.strip_prefix('/')) {
            Some(local) => local.trim_start_matches('/').to_owned(),
            None => format!("//{after}"), // file://server/share
        },
        None => path.trim_start_matches('/').to_owned(),
    };
    Some(if fragment_position(fragment).is_some() { format!("{path}#{fragment}") } else { path })
}

/// Fill in a leading "~" and any %NAME% that `var` knows.
fn expand(text: &str, var: impl Fn(&str) -> Option<String>) -> String {
    let home = text.strip_prefix('~').filter(|rest| rest.is_empty() || rest.starts_with(['\\', '/']));
    if let Some((rest, home)) = home.zip(var("USERPROFILE")) {
        return format!("{home}{rest}");
    }
    let mut out = String::new();
    let mut rest = text;
    while let Some(start) = rest.find('%') {
        let after = &rest[start + 1..];
        out.push_str(&rest[..start]);
        match after.find('%').and_then(|end| Some((var(&after[..end])?, end))) {
            Some((value, end)) => {
                out.push_str(&value);
                rest = &after[end + 1..];
            }
            None => {
                out.push('%');
                rest = after;
            }
        }
    }
    out + rest
}

fn has_drive(path: &str) -> bool {
    matches!(path.as_bytes(), [drive, b':', b'\\', ..] if drive.is_ascii_alphabetic())
}

/// An absolute path with "." and ".." worked out and no trailing slash. None for devices (NUL, \\.\…).
fn tidy(path: &Path) -> Option<PathBuf> {
    let path = std::path::absolute(path).ok()?.display().to_string();
    if path.starts_with(r"\\.\") {
        return None;
    }
    let trimmed = path.trim_end_matches('\\');
    Some(PathBuf::from(if trimmed.ends_with(':') { &path } else { trimmed }))
}

fn look(path: &Path) -> Kind {
    match fs::metadata(path) {
        Ok(meta) if meta.is_dir() => Kind::Dir,
        Ok(_) => Kind::File,
        Err(e) if e.kind() == ErrorKind::PermissionDenied => Kind::Unchecked,
        Err(_) => Kind::Missing,
    }
}

fn target(path: &Path, kind: Kind, (line, col): Position) -> Target {
    Target { path: path.display().to_string(), kind, line, col }
}

/// What `text` points at. A full path always gives a target, perhaps a
/// missing one; a relative path only when something is there, trying each
/// of `bases` in turn. Network paths are looked at only when `network` is
/// set, since that contacts (and may sign in to) the server.
fn resolve(text: &str, bases: &[PathBuf], network: bool, var: impl Fn(&str) -> Option<String>) -> Option<Target> {
    let text = unquote(text);
    let text = from_file_url(&text).unwrap_or(text);
    let text = expand(&text, var).replace('/', "\\");
    // The \\?\ form some tools print.
    let text = match text.strip_prefix(r"\\?\") {
        Some(rest) => rest.strip_prefix(r"UNC\").map_or(rest.to_owned(), |share| format!(r"\\{share}")),
        None => text,
    };
    let (bare, position) = split_position(&text);
    // A file really named "notes#L4" wins over line 4 of "notes".
    let mut readings = vec![(text.as_str(), (None, None))];
    if bare != text {
        readings.push((bare, position));
    }

    let share = text.starts_with(r"\\");
    if share || has_drive(&text) {
        let stated = tidy(Path::new(bare))?;
        if share && !network {
            return Some(target(&stated, Kind::Unchecked, position));
        }
        for (path, position) in readings {
            let Some(path) = tidy(Path::new(path)) else { continue };
            let kind = look(&path);
            if kind != Kind::Missing {
                return Some(target(&path, kind, position));
            }
        }
        return Some(target(&stated, Kind::Missing, position));
    }

    for (path, position) in readings {
        let path = path.trim_start_matches('\\');
        if path.is_empty() || path.contains(':') {
            continue;
        }
        let first = path.split('\\').next().unwrap_or(path);
        for base in bases {
            // "api\docs\plan.md" also works when the open folder is itself "api".
            let named = base.file_name().is_some_and(|name| name.to_string_lossy().eq_ignore_ascii_case(first));
            let parent = base.parent().filter(|_| named);
            for from in [Some(base.as_path()), parent].into_iter().flatten() {
                let Some(full) = tidy(&from.join(path)) else { continue };
                let kind = look(&full);
                if matches!(kind, Kind::File | Kind::Dir) {
                    return Some(target(&full, kind, position));
                }
            }
        }
    }
    None
}

/// Runs off the main thread: a sleeping disk or slow server can take seconds to answer.
#[tauri::command]
pub async fn resolve_path(text: String, bases: Vec<PathBuf>, network: bool) -> Option<Target> {
    tauri::async_runtime::spawn_blocking(move || resolve(&text, &bases, network, |name| std::env::var(name).ok()))
        .await
        .ok()
        .flatten()
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    /// A folder "api" holding "docs\my plan.md" and "docs\odd#L4", removed when dropped.
    struct Folder(PathBuf);

    impl Folder {
        fn new(test: &str) -> Self {
            let top = std::env::temp_dir().join(format!("inkwell-paths-{}-{test}", std::process::id()));
            fs::create_dir_all(top.join(r"api\docs")).unwrap();
            fs::write(top.join(r"api\docs\my plan.md"), "x").unwrap();
            fs::write(top.join(r"api\docs\odd#L4"), "x").unwrap();
            Folder(top)
        }
        fn root(&self) -> PathBuf {
            self.0.join("api")
        }
        fn plan(&self) -> String {
            self.root().join(r"docs\my plan.md").display().to_string()
        }
        fn find(&self, text: &str) -> Option<Target> {
            let top = self.0.display().to_string();
            resolve(text, &[self.root()], false, |name| matches!(name, "USERPROFILE" | "TOP").then(|| top.clone()))
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn file(path: &str, line: Option<usize>, col: Option<usize>) -> Option<Target> {
        Some(Target { path: path.into(), kind: Kind::File, line, col })
    }

    #[test]
    fn splits_positions() {
        assert_eq!(split_position("a.md"), ("a.md", (None, None)));
        assert_eq!(split_position("a.md:42"), ("a.md", (Some(42), None)));
        assert_eq!(split_position("a.md:42:7:"), ("a.md", (Some(42), Some(7))));
        assert_eq!(split_position("a.md#L42"), ("a.md", (Some(42), None)));
        assert_eq!(split_position("a.md#L42C7"), ("a.md", (Some(42), Some(7))));
        assert_eq!(split_position("a.md#L42-L50"), ("a.md", (Some(42), None)));
        for whole in ["a.md#Later", "a#b.md", r"C:\a.md", "a:b", ":42"] {
            assert_eq!(split_position(whole), (whole, (None, None)));
        }
    }

    #[test]
    fn finds_full_paths_however_written() {
        let f = Folder::new("full");
        let plan = f.plan();
        let slashes = plan.replace('\\', "/");
        let url = format!("file:///{}", slashes.replace(' ', "%20"));
        for text in [
            plan.clone(),
            format!("  \"{plan}\"\r\n"),
            format!("'{plan}'"),
            slashes,
            url.clone(),
            format!("{url}#heading"),
            format!(r"\\?\{plan}"),
            r"~\api\docs\my plan.md".into(),
            "%TOP%/api/docs/../docs/my plan.md".into(),
        ] {
            assert_eq!(f.find(&text), file(&plan, None, None), "{text}");
        }
        for text in [format!("{plan}:42"), format!("\"{plan}:42\""), format!("\"{plan}\":42"), format!("{url}#L42")] {
            assert_eq!(f.find(&text), file(&plan, Some(42), None), "{text}");
        }
        let odd = f.root().join(r"docs\odd#L4").display().to_string();
        assert_eq!(f.find(&odd), file(&odd, None, None));
    }

    #[test]
    fn finds_relative_paths_in_the_open_folders() {
        let f = Folder::new("relative");
        let plan = f.plan();
        for text in [r"docs\my plan.md", "./docs/my plan.md", "/docs/my plan.md", "api/docs/my plan.md"] {
            assert_eq!(f.find(text), file(&plan, None, None), "{text}");
        }
        assert_eq!(f.find("docs/my plan.md:3:9"), file(&plan, Some(3), Some(9)));
        assert_eq!(f.find("docs/").unwrap().kind, Kind::Dir);
        for text in ["docs/nope.md", "", "/", "C:docs", "%NOPE%/a.md"] {
            assert_eq!(f.find(text), None, "{text}");
        }
    }

    #[test]
    fn reports_folders_and_missing_files() {
        let f = Folder::new("kinds");
        let root = f.root().display().to_string();
        assert_eq!(f.find(&format!(r"{root}\")), Some(Target { path: root.clone(), kind: Kind::Dir, line: None, col: None }));
        let gone = format!(r"{root}\gone.md");
        assert_eq!(f.find(&format!("{gone}:5")), Some(Target { path: gone, kind: Kind::Missing, line: Some(5), col: None }));
        assert_eq!(f.find(r"C:\").unwrap().path, r"C:\");
        assert_eq!(f.find(r"\\.\PhysicalDrive0"), None);
    }

    #[test]
    fn leaves_network_paths_alone_until_asked() {
        let f = Folder::new("network");
        let want = Some(Target { path: r"\\server\share\a b.md".into(), kind: Kind::Unchecked, line: Some(4), col: None });
        for text in [r"\\server\share\a b.md:4", "//server/share/a b.md:4", "file://server/share/a%20b.md#L4", r"\\?\UNC\server\share\a b.md:4"] {
            assert_eq!(f.find(text), want, "{text}");
        }
    }
}
