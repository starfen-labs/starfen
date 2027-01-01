//! Tells the program which commit it is built from, so that a build between two releases has a name
//! of its own. `src/version.rs` makes that name. Away from the repository, nothing is told.

use std::{env, fs, path::Path, process::Command};

fn main() {
    page();
    println!("cargo:rerun-if-env-changed=STARFEN_VERSION");
    // What the program is made of. A build of the same sources keeps the name that it has.
    for part in ["build.rs", "Cargo.toml", "src"] {
        println!("cargo:rerun-if-changed={part}");
    }
    // The whole name, said from outside: for a release that is built before its tag is there.
    if let Some(named) = env::var("STARFEN_VERSION")
        .ok()
        .filter(|name| !name.is_empty())
    {
        return tell("VERSION", &named);
    }
    // Only its own repository counts, not one that somebody put the sources into.
    if !matches!(
        git(&["rev-parse", "--show-prefix"]).as_deref(),
        Some("" | "server/")
    ) {
        return;
    }
    let Some(commit) = git(&["rev-parse", "--short=7", "HEAD"]) else {
        return;
    };
    for (place, parts) in [
        ("--absolute-git-dir", ["HEAD", "logs/HEAD"]),
        ("--git-common-dir", ["refs/tags", "packed-refs"]),
    ] {
        let Some(folder) = git(&["rev-parse", place]) else {
            continue;
        };
        // Only what is there: Cargo takes a file that's missing as one that changed.
        for part in parts.map(|part| Path::new(&folder).join(part)) {
            if let Ok(found) = part.canonicalize() {
                println!("cargo:rerun-if-changed={}", found.display());
            }
        }
    }
    // "v0.2.0-17-g3f9a1c2": the last release, and how many commits came after it.
    let far = git(&["describe", "--tags", "--long", "--match", "v[0-9]*"]);
    let since = far.as_deref().and_then(|far| {
        let (release, commits) = far.rsplit_once("-g")?.0.rsplit_once('-')?;
        Some((release.strip_prefix('v')?, commits))
    });
    match since {
        Some((released, commits)) => {
            tell("RELEASED", released);
            tell("COMMITS", commits);
        }
        None => tell(
            "COMMITS",
            &git(&["rev-list", "--count", "HEAD"]).unwrap_or_default(),
        ),
    }
    tell("COMMIT", &commit);
    // With something that isn't committed, only the time tells two builds apart.
    let changed = git(&["--no-optional-locks", "status", "--porcelain"]);
    if changed.is_some_and(|changes| !changes.is_empty()) {
        let now = Command::new("date").arg("+%Y%m%dT%H%M").output().ok();
        let now = now.map(|now| String::from_utf8_lossy(&now.stdout).trim().to_owned());
        tell("BUILT", now.as_deref().unwrap_or("changed"));
    }
}

fn tell(what: &str, value: &str) {
    println!("cargo:rustc-env=STARFEN_{what}={value}");
}

/// Writes down the files of the web client for `src/api/web.rs` to carry, as they are in the folder
/// that `STARFEN_WEB_DIST` names. Without that there are none, and nothing here needs Node.
fn page() {
    println!("cargo:rerun-if-env-changed=STARFEN_WEB_DIST");
    let mut files = Vec::new();
    let named = env::var("STARFEN_WEB_DIST").ok();
    if let Some(named) = named.filter(|dir| !dir.is_empty()) {
        let Ok(dist) = Path::new(&named).canonicalize() else {
            panic!("STARFEN_WEB_DIST names {named}, and nothing is there. Build the page first.");
        };
        println!("cargo:rerun-if-changed={}", dist.display());
        gather(&dist, &dist, &mut files);
        files.sort();
        assert!(
            files.iter().any(|(name, _)| name == "index.html"),
            "STARFEN_WEB_DIST names {named}, which has no index.html. Build the page first."
        );
    }
    let mut table = "const FILES: &[(&str, &[u8])] = &[\n".to_owned();
    for (name, path) in files {
        table += &format!("    ({name:?}, include_bytes!({path:?})),\n");
    }
    table += "];\n";
    let out = env::var("OUT_DIR").unwrap_or_default();
    fs::write(Path::new(&out).join("web.rs"), table).expect("the list of the web client's files");
}

/// Every file below a folder, by its address from there and where it is.
fn gather(top: &Path, dir: &Path, files: &mut Vec<(String, String)>) {
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = entry.path();
        if path.is_dir() {
            gather(top, &path, files);
        } else if let Ok(name) = path.strip_prefix(top) {
            let name = name.to_string_lossy().replace('\\', "/");
            files.push((name, path.to_string_lossy().into_owned()));
        }
    }
}

/// What git answers, asked in this folder. Nothing if there is no git, or no repository.
fn git(asks: &[&str]) -> Option<String> {
    let here = env::var("CARGO_MANIFEST_DIR").ok()?;
    let answer = Command::new("git")
        .current_dir(here)
        .args(asks)
        .output()
        .ok()?;
    answer
        .status
        .success()
        .then(|| String::from_utf8_lossy(&answer.stdout).trim().to_owned())
}
