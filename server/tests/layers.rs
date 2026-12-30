//! Each layer only uses those below it. Reading the source is enough to check that.

use std::{
    fs,
    path::{Path, PathBuf},
};

/// What each layer must stay unaware of.
const RULES: &[(&str, &[&str])] = &[
    (
        "objects",
        &[
            "axum",
            "rusqlite",
            "tokio",
            "api::",
            "computers::",
            "personal::",
            "store::",
            "working::",
        ],
    ),
    (
        "store",
        &[
            "axum",
            "tokio",
            "api::",
            "computers::",
            "personal::",
            "working::",
        ],
    ),
    (
        "keys",
        &[
            "axum",
            "rusqlite",
            "api::",
            "computers::",
            "personal::",
            "working::",
        ],
    ),
    (
        "computers",
        &[
            "axum",
            "rusqlite",
            "api::",
            "personal::",
            "store::",
            "working::",
        ],
    ),
    (
        "working",
        &["axum", "rusqlite", "api::", "computers::", "personal::"],
    ),
    ("personal", &["axum", "rusqlite", "api::"]),
    ("api", &["rusqlite"]),
];

#[test]
fn each_layer_only_uses_those_below_it() {
    let src = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    for (layer, forbidden) in RULES {
        let files = rust_files(&src.join(layer));
        assert!(!files.is_empty(), "{layer} has no code");
        for file in files {
            let code = fs::read_to_string(&file).unwrap();
            for name in *forbidden {
                assert!(!code.contains(name), "{} uses {name}", file.display());
            }
        }
    }
}

/// Everything else works with any agent. That's why a new one only needs a folder of its own, and a
/// line in the list of all agents.
#[test]
fn an_agent_is_only_known_by_name_in_its_own_folder() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR"));
    let agents = root.join("src/working/agents");
    let mut files = rust_files(&root.join("src"));
    files.push(root.join("playground.html"));
    files.retain(|file| *file != agents.join("mod.rs"));
    for entry in fs::read_dir(&agents).unwrap() {
        let folder = entry.unwrap().path();
        if !folder.is_dir() {
            continue;
        }
        let module = folder.file_name().unwrap().to_str().unwrap();
        let name = module.split('_').next().unwrap();
        for file in files.iter().filter(|file| !file.starts_with(&folder)) {
            // An agent may read the files of another one, but never use its code.
            let is_agent = file.starts_with(&agents) && file.parent() != Some(&agents);
            let name = match is_agent {
                true => &format!("{module}::"),
                false => name,
            };
            let code = fs::read_to_string(file).unwrap().to_lowercase();
            let is_comment = |line: &&str| line.trim_start().starts_with("//");
            let mut code = code.lines().filter(|line| !is_comment(line));
            assert!(
                !code.any(|line| line.contains(name)),
                "{} knows {name}",
                file.display()
            );
        }
    }
}

/// Only one file knows how each provider wants things written, so a new one needs a file of its
/// own, and a line that says who talks like that.
#[test]
fn a_format_is_only_known_where_models_come_from() {
    let personal = Path::new(env!("CARGO_MANIFEST_DIR")).join("src/personal");
    let providers = personal.join("providers");
    let is_format = |file: &PathBuf| {
        let code = fs::read_to_string(file).unwrap();
        code.contains("impl Format for")
    };
    let formats = rust_files(&providers).into_iter().filter(is_format);
    let formats = formats.map(|file| file.file_stem().unwrap().to_str().unwrap().to_owned());
    let formats: Vec<_> = formats.collect();
    for format in ["anthropic", "openai"] {
        assert!(formats.contains(&format.into()), "{formats:?}");
    }
    let mut files = rust_files(&personal);
    files.retain(|file| !file.starts_with(&providers));
    for file in files {
        let code = fs::read_to_string(&file).unwrap();
        for format in &formats {
            let is_comment = |line: &&str| line.trim_start().starts_with("//");
            let mut lines = code.lines().filter(|line| !is_comment(line));
            assert!(
                !lines.any(|line| line.to_lowercase().contains(format)),
                "{} knows {format}",
                file.display()
            );
        }
    }
}

/// The rest of the Personal Agent asks its way to remember at a few points, and never knows the
/// files of one. That's why another way only needs a file of its own.
#[test]
fn the_files_of_a_way_to_remember_are_only_known_there() {
    let personal = Path::new(env!("CARGO_MANIFEST_DIR")).join("src/personal");
    let ways = personal.join("scopes/memory");
    let mut files = rust_files(&personal);
    files.retain(|file| !file.starts_with(&ways));
    for file in files {
        let code = fs::read_to_string(&file).unwrap();
        for name in ["memory/", "MEMORY.md"] {
            let is_comment = |line: &&str| line.trim_start().starts_with("//");
            let mut lines = code.lines().filter(|line| !is_comment(line));
            assert!(
                !lines.any(|line| line.contains(name)),
                "{} knows {name}",
                file.display()
            );
        }
    }

    // None of them knows the folder of another one.
    let ways = rust_files(&ways);
    for file in &ways {
        let code = fs::read_to_string(file).unwrap();
        for other in ways.iter().filter(|other| *other != file) {
            let folder = format!("memory/{}", other.file_stem().unwrap().to_str().unwrap());
            assert!(!code.contains(&folder), "{} knows {folder}", file.display());
        }
    }
}

fn rust_files(dir: &Path) -> Vec<PathBuf> {
    let mut files = Vec::new();
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            files.extend(rust_files(&path));
        } else if path.extension().is_some_and(|extension| extension == "rs") {
            files.push(path);
        }
    }
    files
}
