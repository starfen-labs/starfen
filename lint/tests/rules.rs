//! Rules about all of Starfen's source that a program can check, one test each. `cargo test` here
//! runs them, and so does CI.

use std::{
    collections::HashSet,
    fs,
    path::{Path, PathBuf},
};

/// How many lines a comment may have.
const LONGEST: usize = 2;

/// What may be in `server/` besides Rust and docs in Markdown.
const NOT_RUST: [&str; 8] = [
    // Cargo's and cargo deny's own.
    "Cargo.toml",
    "Cargo.lock",
    "deny.toml",
    // The page for a browser, and its icons.
    "playground.html",
    "icons/apple-touch-icon.png",
    "icons/favicon.ico",
    "icons/favicon.svg",
    // The tables, as SQLite reads them.
    "src/store/schema.sql",
];

/// What the name of a made-up file may end in.
const ENDINGS: [&str; 21] = [
    "txt", "md", "png", "jpg", "jpeg", "gif", "webp", "pdf", "csv", "html", "pptx", "docx", "xlsx",
    "zip", "mp3", "mp4", "log", "json", "toml", "yml", "yaml",
];

/// What a made-up host may end in.
const DOMAINS: [&str; 10] = [
    "com", "net", "org", "io", "dev", "app", "ai", "example", "test", "invalid",
];

/// What the name of a made-up model may begin with.
const MODELS: [&str; 5] = ["gpt-", "claude-", "qwen", "llama", "gemini"];

/// Words in the names of real models. New models come all the time, so no code may look for these.
const MODEL_WORDS: [&str; 13] = [
    "gpt", "opus", "sonnet", "haiku", "fable", "llama", "mistral", "deepseek", "mini", "nano",
    "flash", "lite", "luna",
];

/// Names in the examples of standards, which tests take as they are.
const STANDARDS: [&str; 1] = [
    // RFC 9449 signed a proof with this address in it.
    "resource.example.org",
];

/// What an `@Observable` class of the Mac app tells its views with. `Registrar.swift` says why.
const REGISTRAR: &str = "@ObservationIgnored private let _$observationRegistrar = Registrar()";

/// The file of the Mac app that says how a field is used, and why SwiftUI's own ways aren't enough.
const FIELDS: &str = "Sources/Starfen/Design/Fields.swift";

/// Whose home folder a path may name: people who are made up. A real one tells whose computer it was.
const HOMES: [&str; 3] = ["mia", "kim", "me"];

/// This file, which names a folder of nobody's to try that rule with.
const RULES: &str = "lint/tests/rules.rs";

/// Where each project says which version it is. They are released together, under one tag.
const VERSIONS: [&str; 2] = ["server/Cargo.toml", "apps/mac/scripts/Info.plist"];

#[test]
fn the_server_is_rust() {
    let server = root().join("server");
    let other: Vec<String> = files(&server)
        .iter()
        .map(|path| relative(&server, path))
        .filter(|name| !name.ends_with(".rs") && !name.ends_with(".md"))
        .filter(|name| !NOT_RUST.contains(&name.as_str()))
        .collect();
    assert!(
        other.is_empty(),
        "The server is Rust, with docs in Markdown. Write these in Rust, or name one that has to stay in NOT_RUST:\n{}",
        other.join("\n")
    );
}

#[test]
fn comments_are_at_most_two_lines() {
    let root = root();
    let mut long = Vec::new();
    for path in files(&root) {
        let name = relative(&root, &path);
        let Ok(text) = fs::read_to_string(&path) else {
            continue;
        };
        for (line, lines) in comments(&name, &text) {
            if lines > LONGEST {
                long.push(format!("{name}:{line} has {lines} lines"));
            }
        }
    }
    assert!(
        long.is_empty(),
        "Keep each comment to {LONGEST} lines:\n{}",
        long.join("\n")
    );
}

#[test]
fn a_comment_is_counted_in_lines() {
    let rust = "// one\n// two\n// three\nfn a() {}\n/// four\nfn b() {} // five\n/* six */\n";
    assert_eq!(comments("a.rs", rust), [(1, 3), (5, 1), (7, 1)]);
    let swift = "/// one\n/// two\n/// three\nfunc a() {}\n// four\nlet b = 1 // five\n";
    assert_eq!(comments("a.swift", swift), [(1, 3), (5, 1)]);
    let page = "<!--\nA page.\n-->\n<script>\n  // one\n  /* two\n  three */\n</script>\n";
    assert_eq!(comments("a.html", page), [(1, 3), (5, 1), (6, 2)]);
    let settings = "# one\n# two\nkey = \"# not one\"\n";
    assert_eq!(comments("a.toml", settings), [(1, 2)]);
    let script = "#!/bin/sh\n# one\n# two\nset -eu\n  # three\necho '# not one'\n";
    assert_eq!(comments("scripts/build", script), [(2, 2), (5, 1)]);
    assert_eq!(comments("LICENSE", "# not one\n"), []);
}

#[test]
fn views_are_told_of_a_change_once_it_is_made() {
    let mac = root().join("apps/mac");
    let mut early = Vec::new();
    for path in files(&mac) {
        let name = relative(&mac, &path);
        let Ok(code) = fs::read_to_string(&path) else {
            continue;
        };
        let watched = |line: &&str| line.trim_start().starts_with("@Observable");
        let classes = code.lines().filter(watched).count();
        if name.ends_with(".swift") && classes != code.matches(REGISTRAR).count() {
            early.push(name);
        }
    }
    assert!(
        early.is_empty(),
        "Give each `@Observable` class this line, or its views miss changes: {REGISTRAR}\n{}",
        early.join("\n")
    );
}

#[test]
fn a_field_never_begins_anew() {
    let mac = root().join("apps/mac");
    let mut ending = Vec::new();
    for path in files(&mac) {
        let name = relative(&mac, &path);
        let Ok(code) = fs::read_to_string(&path) else {
            continue;
        };
        let ends = code.contains(".onSubmit") || code.contains("prompt: Text(");
        if name.ends_with(".swift") && name != FIELDS && ends {
            ending.push(name);
        }
    }
    assert!(
        ending.is_empty(),
        "Use `.onReturn` for `.onSubmit`, and `HintField` for a `prompt`, or the app can stand still:\n{}",
        ending.join("\n")
    );
}

#[test]
fn nothing_depends_on_what_a_model_is_called() {
    let root = root();
    let mut guesses = Vec::new();
    for place in ["server", "apps/mac/Sources"] {
        for path in files(&root.join(place)) {
            let name = relative(&root, &path);
            let is_code = [".rs", ".swift", ".html"]
                .iter()
                .any(|end| name.ends_with(end));
            let Ok(code) = fs::read_to_string(&path) else {
                continue;
            };
            if is_code && !name.starts_with("server/tests/") {
                let found = model_words(&code).into_iter();
                guesses.extend(found.map(|(line, word)| format!("{name}:{line}: {word}")));
            }
        }
    }
    assert!(
        guesses.is_empty(),
        "Take what a provider's list says about a model, or let the user pick, but never guess by its name:\n{}",
        guesses.join("\n")
    );
}

#[test]
fn a_guess_by_the_name_of_a_model_is_found() {
    let code = "id.starts_with(\"gpt-\")\nline == \"Opus\" || line == 'mini'\nlet all = \"mp3 ogg opus\";\n#[cfg(test)]\n\"mini\"";
    assert_eq!(model_words(code), [(1, "gpt-"), (2, "Opus"), (2, "mini")]);
}

#[test]
fn tests_take_made_up_names_from_scenarios() {
    let server = root().join("server");
    let mut own: HashSet<String> = STANDARDS.map(str::to_owned).into();
    let mut tests = Vec::new();
    for path in files(&server) {
        let name = relative(&server, &path);
        let Ok(code) = fs::read_to_string(&path) else {
            continue;
        };
        if name == "playground.html" {
            own.extend(names(&code).into_iter().map(str::to_owned));
        } else if name.ends_with(".rs") {
            let split = match name.starts_with("tests/") {
                true => 0,
                false => code.find("#[cfg(test)]").unwrap_or(code.len()),
            };
            for (at, text) in texts(&code) {
                if at < split {
                    own.extend(names(text).into_iter().map(str::to_owned));
                }
            }
            tests.push((name, split, code));
        }
    }
    let mut made_up = Vec::new();
    for (name, split, code) in &tests {
        for (at, text) in texts(code) {
            for one in names(text) {
                if at >= *split && !own.contains(one) {
                    let line = code[..at].matches('\n').count() + 1;
                    made_up.push(format!("{name}:{line}: {one}"));
                }
            }
        }
    }
    assert!(
        made_up.is_empty(),
        "Tests take made-up files, models, email addresses and hosts from scenarios/:\n{}",
        made_up.join("\n")
    );
}

#[test]
fn made_up_names_are_found_in_code() {
    let code = "let a = '\"'; // \"not.txt\"\nlet b = \"photos/sea.txt\";\n/* \"no.md\" */ let c = r#\"to \"mia@example.com\"\"#;\nfn d<'a>(e: &'a str) -> &'static str { b\"\\\"\" }\n";
    let found: Vec<&str> = texts(code).into_iter().map(|(_, text)| text).collect();
    assert_eq!(found, ["photos/sea.txt", "to \"mia@example.com\"", "\\\""]);
    let said = "Ask gpt-9-mini at https://Mac.Example.ts.net:443/ about sea.txt.";
    assert_eq!(names(said), ["gpt-9-mini", "Mac.Example.ts.net", "sea.txt"]);
    assert!(names("Version 1.5 of {files.plan}, from claude, e.g. now.").is_empty());
}

#[test]
fn workflows_are_entries_or_parts() {
    let mut wrong = Vec::new();
    for (name, text) in workflows() {
        match starts_alone(&name) {
            None => wrong.push(format!(
                "{name}: name an entry ci, release or pr-*, and a part check-*, build-* or publish-*"
            )),
            Some(false) if triggers(&text) != ["workflow_call"] => wrong.push(format!(
                "{name}: a part runs only when an entry calls it, by `on: workflow_call`"
            )),
            _ => {}
        }
    }
    assert!(
        wrong.is_empty(),
        "Workflows are entries or parts:\n{}",
        wrong.join("\n")
    );
}

#[test]
fn workflows_are_named_like_their_files() {
    let mut wrong = Vec::new();
    for (file, text) in workflows() {
        let name = spelled(&file);
        if title(&text) != Some(name.as_str()) {
            wrong.push(format!("{file}: name: {name}"));
        }
    }
    assert!(
        wrong.is_empty(),
        "A workflow's name is its file's name in words:\n{}",
        wrong.join("\n")
    );
}

#[test]
fn a_file_name_is_spelled_in_words() {
    assert_eq!(spelled("ci.yml"), "CI");
    assert_eq!(spelled("pr-title.yml"), "PR title");
    assert_eq!(spelled("check-dependencies.yml"), "Check dependencies");
    assert_eq!(
        title("name: Check server\n\non: workflow_call\n"),
        Some("Check server")
    );
    assert_eq!(title("name: \"CI\"\n"), Some("CI"));
    assert_eq!(title("on: push\njobs:\n  a:\n    name: A\n"), None);
}

#[test]
fn a_workflow_is_told_by_its_name_and_triggers() {
    assert_eq!(starts_alone("ci.yml"), Some(true));
    assert_eq!(starts_alone("pr-title.yml"), Some(true));
    assert_eq!(starts_alone("check-server.yml"), Some(false));
    for name in [
        "ci-server.yml",
        "test-app.yml",
        "check-.yml",
        "check-app.yaml",
        "Check-app.yml",
    ] {
        assert_eq!(starts_alone(name), None, "{name}");
    }
    let entry = "name: CI\n\non:\n  pull_request:\n  push:\n    branches: [main]\n\njobs:\n";
    assert_eq!(triggers(entry), ["pull_request", "push"]);
    assert_eq!(triggers("on: workflow_call\n"), ["workflow_call"]);
    assert_eq!(
        triggers("on: [push, pull_request]\n"),
        ["push", "pull_request"]
    );
}

#[test]
fn nothing_names_a_folder_of_a_real_computer() {
    let root = root();
    let mut real = Vec::new();
    for path in files(&root) {
        let name = relative(&root, &path);
        let Ok(text) = fs::read_to_string(&path) else {
            continue;
        };
        if name != RULES {
            let found = homes(&text).into_iter();
            real.extend(found.map(|(line, who)| format!("{name}:{line}: /Users/{who}")));
        }
    }
    assert!(
        real.is_empty(),
        "A path names the home of somebody made up, such as /Users/{}, and never a real one:\n{}",
        HOMES[0],
        real.join("\n")
    );
}

#[test]
fn a_folder_of_a_real_computer_is_found() {
    let text = "cd /Users/mia/Desktop\nopen \"/Users/somebody/Desktop\"\nls /Users/$USER /Users/\n";
    assert_eq!(homes(text), [(2, "somebody")]);
}

#[test]
fn the_app_knows_where_its_sources_are_only_while_it_is_developed() {
    let sources = root().join("apps/mac/Sources");
    let mut out = Vec::new();
    for path in files(&sources) {
        let name = relative(&sources, &path);
        let Ok(code) = fs::read_to_string(&path) else {
            continue;
        };
        if name.ends_with(".swift") {
            let found = source_paths(&code).into_iter();
            out.extend(found.map(|line| format!("{name}:{line}")));
        }
    }
    assert!(
        out.is_empty(),
        "Put `#filePath` between `#if DEBUG` and `#endif`, or the app that goes out names folders of the Mac that built it:\n{}",
        out.join("\n")
    );
}

#[test]
fn a_source_path_that_would_go_out_is_found() {
    let code = "#if DEBUG\nlet a = #filePath\n#else\nlet a = #filePath\n#endif\n/// Not `#filePath`.\nfunc b(c: String = #filePath) {}\n#if os(macOS)\n#if DEBUG\nlet d = #filePath\n#endif\nlet e = #filePath\n#endif\n";
    assert_eq!(source_paths(code), [4, 7, 12]);
}

#[test]
fn the_made_up_day_is_only_in_a_build_that_asks_for_it() {
    let sources = root().join("apps/mac/Sources");
    let mut out = Vec::new();
    for path in files(&sources) {
        let name = relative(&sources, &path);
        let Ok(code) = fs::read_to_string(&path) else {
            continue;
        };
        if !name.ends_with(".swift") {
            continue;
        }
        // The made-up world is such a build's as a whole. The app names it only where one is asked for.
        if name.starts_with("StarfenDemo/") && !is_whole(&code) {
            out.push(format!("{name}: all of it"));
        } else if name.starts_with("Starfen/") {
            let found = outside(&code, "DEMO", "StarfenDemo").into_iter();
            out.extend(found.map(|line| format!("{name}:{line}")));
        }
    }
    assert!(
        out.is_empty(),
        "Put the made-up day between `#if DEMO` and `#endif`, or the app that goes out brings it along:\n{}",
        out.join("\n")
    );
}

#[test]
fn the_made_up_day_in_what_goes_out_is_found() {
    let code = "import AppKit\n#if DEMO\nimport StarfenDemo\n#else\nimport StarfenDemo\n#endif\nimport StarfenDemo\n";
    assert_eq!(outside(code, "DEMO", "StarfenDemo"), [5, 7]);
    assert!(is_whole("#if DEMO\nimport Foundation\n#endif\n"));
    assert!(!is_whole(
        "import Foundation\n#if DEMO\nlet a = 1\n#endif\n"
    ));
}

#[test]
fn every_project_says_the_same_version() {
    let root = root();
    let mut said: Vec<(&str, String)> = Vec::new();
    for name in VERSIONS {
        // A project that isn't there yet, such as a client in a repository that's only begun, says none.
        let Ok(text) = fs::read_to_string(root.join(name)) else {
            continue;
        };
        let version = version(name, &text).unwrap_or_else(|| panic!("{name} says no version."));
        said.push((name, version.to_owned()));
    }
    for (name, version) in &said {
        let (first, theirs) = &said[0];
        assert!(
            is_release(version),
            "{name} says {version}. A file says three numbers, such as 0.2.0. What a build in between is called is worked out as it's built."
        );
        assert_eq!(
            version, theirs,
            "{name} says {version}, and {first} says {theirs}. What is released together has one version: change them in the same pull request."
        );
    }
}

#[test]
fn a_version_is_found_in_each_kind_of_file() {
    let cargo =
        "[package]\nname = \"a\"\nversion = \"0.2.0\"\n\n[dependencies]\nb = { version = \"1\" }\n";
    assert_eq!(version("server/Cargo.toml", cargo), Some("0.2.0"));
    assert_eq!(
        version("server/Cargo.toml", "[dependencies]\nversion = \"1\"\n"),
        None
    );
    let plist = "<key>CFBundleShortVersionString</key>\n\t<string>0.2.0</string>\n<key>CFBundleVersion</key>\n<string>7</string>";
    assert_eq!(version("apps/mac/scripts/Info.plist", plist), Some("0.2.0"));
    assert!(is_release("0.2.0") && is_release("12.0.3"));
    assert!(
        !is_release("0.2")
            && !is_release("0.2.0-dev.3")
            && !is_release("v0.2.0")
            && !is_release("0..1")
    );
}

/// The repository, with this folder in it.
fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("..")
}

/// The version that a project's own file says: of the package in a `Cargo.toml`, of the app in an `Info.plist`.
fn version<'a>(name: &str, text: &'a str) -> Option<&'a str> {
    if name.ends_with(".plist") {
        let after = text.split_once("<key>CFBundleShortVersionString</key>")?.1;
        return Some(after.split_once("<string>")?.1.split_once("</string>")?.0);
    }
    let package = text.split_once("[package]")?.1;
    let package = package.split_once("\n[").map_or(package, |(own, _)| own);
    let line = package.lines().find(|line| line.starts_with("version"))?;
    Some(line.split_once('"')?.1.split_once('"')?.0)
}

/// Whether these are three numbers with dots between, as a release is called.
fn is_release(version: &str) -> bool {
    let parts: Vec<&str> = version.split('.').collect();
    parts.len() == 3
        && parts
            .iter()
            .all(|part| !part.is_empty() && part.bytes().all(|digit| digit.is_ascii_digit()))
}

/// Every file under `dir`, apart from what's built and what git keeps out. A folder that isn't
/// there yet, such as `server/` in a repository that's only begun, has none.
fn files(dir: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    if !dir.exists() {
        return found;
    }
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy();
        let kept_out = [
            "target",
            ".build",
            ".git",
            "node_modules",
            ".DS_Store",
            ".env",
        ];
        if kept_out.contains(&&*name) {
            continue;
        }
        if path.is_dir() {
            found.extend(files(&path));
        } else {
            found.push(path);
        }
    }
    found
}

/// Where `path` is from `root`, with `/` between folders.
fn relative(root: &Path, path: &Path) -> String {
    let path = path.strip_prefix(root).unwrap();
    path.to_string_lossy().replace('\\', "/")
}

type Around = (&'static str, &'static str);

/// What begins a comment on a line of its own, and what goes around one of several lines.
fn marks(name: &str, text: &str) -> (&'static [&'static str], &'static [Around]) {
    match name.rsplit('.').next() {
        Some("rs" | "swift") => (&["//"], &[("/*", "*/")]),
        Some("html") => (&["//"], &[("/*", "*/"), ("<!--", "-->")]),
        Some("svg" | "plist") => (&[], &[("<!--", "-->")]),
        Some("yml" | "yaml" | "toml" | "sh" | "py") => (&["#"], &[]),
        Some("sql") => (&["--"], &[("/*", "*/")]),
        // A script has no ending. Its first line says what runs it.
        _ if text.starts_with("#!") => (&["#"], &[]),
        _ => (&[], &[]),
    }
}

/// Where each comment begins, counted from 1, and how many lines it has.
fn comments(name: &str, text: &str) -> Vec<(usize, usize)> {
    let (starts, arounds) = marks(name, text);
    let lines: Vec<&str> = text.lines().map(str::trim_start).collect();
    let is_line =
        |line: &str| !line.starts_with("#!") && starts.iter().any(|s| line.starts_with(s));
    let mut found = Vec::new();
    let mut at = 0;
    while at < lines.len() {
        let first = at;
        if let Some((begin, end)) = arounds
            .iter()
            .find(|(begin, _)| lines[at].starts_with(begin))
        {
            if !lines[at][begin.len()..].contains(end) {
                at += 1;
                while at < lines.len() && !lines[at].contains(end) {
                    at += 1;
                }
            }
            at += 1;
        } else if is_line(lines[at]) {
            while at < lines.len() && is_line(lines[at]) {
                at += 1;
            }
        } else {
            at += 1;
            continue;
        }
        found.push((first + 1, at.min(lines.len()) - first));
    }
    found
}

/// Each text in quotes in Rust code, by where it starts, leaving out what's in comments.
fn texts(code: &str) -> Vec<(usize, &str)> {
    let mut found = Vec::new();
    let mut at = 0;
    while let Some(first) = code[at..].chars().next() {
        let rest = &code[at..];
        let word = rest
            .find(|c: char| !(c.is_alphanumeric() || c == '_'))
            .unwrap_or(rest.len());
        let mut text = |start: usize, (inside, end, len): (usize, usize, usize)| {
            found.push((at, &code[at + start + inside..at + start + end]));
            start + len
        };
        at += if rest.starts_with("//") {
            rest.find('\n').unwrap_or(rest.len())
        } else if rest.starts_with("/*") {
            rest.find("*/").map_or(rest.len(), |end| end + 2)
        } else if let Some(len) = letter(rest) {
            len
        } else if ["r", "br", "cr"].contains(&&rest[..word]) {
            quoted(&rest[word - 1..]).map_or(word, |found| text(word - 1, found))
        } else if word > 0 {
            word
        } else {
            quoted(rest).map_or(first.len_utf8(), |found| text(0, found))
        };
    }
    found
}

/// Each text that's only a word from the name of a model, by its line, leaving out what's in tests.
fn model_words(code: &str) -> Vec<(usize, &str)> {
    let code = code.split("#[cfg(test)]").next().unwrap_or(code);
    let mut found = Vec::new();
    for (line, text) in code.lines().enumerate() {
        let parts = text.split(['"', '\'', '`']);
        found.extend(parts.map(|part| (line + 1, part)));
    }
    found.retain(|(_, part)| {
        let word = part.trim_matches(['-', '_', '.', ' ']).to_lowercase();
        MODEL_WORDS.contains(&&*word)
    });
    found
}

/// How long a letter in single quotes at the start of `rest` is, if there is one there.
fn letter(rest: &str) -> Option<usize> {
    let mut chars = rest.char_indices();
    if chars.next()?.1 != '\'' {
        return None;
    }
    if chars.next()?.1 == '\\' {
        chars.next()?;
        return chars.find(|(_, c)| *c == '\'').map(|(at, _)| at + 1);
    }
    let (at, second) = chars.next()?;
    (second == '\'').then_some(at + 1)
}

/// A text in quotes at the start of `rest`, raw or not: where its inside begins and ends, and how
/// long it is with its quotes.
fn quoted(rest: &str) -> Option<(usize, usize, usize)> {
    if let Some(raw) = rest.strip_prefix('r') {
        let hashes = raw.len() - raw.trim_start_matches('#').len();
        let inside = 2 + hashes;
        raw[hashes..].strip_prefix('"')?;
        let end = inside + rest[inside..].find(&format!("\"{}", "#".repeat(hashes)))?;
        return Some((inside, end, end + 1 + hashes));
    }
    rest.strip_prefix('"')?;
    let mut escaped = false;
    for (at, c) in rest.char_indices().skip(1) {
        match c {
            _ if escaped => escaped = false,
            '\\' => escaped = true,
            '"' => return Some((1, at, at + 1)),
            _ => {}
        }
    }
    None
}

/// The names of files, models, email addresses and hosts in a text, which might be made up.
fn names(text: &str) -> Vec<&str> {
    let part = |c: char| c.is_ascii_alphanumeric() || "._-+@".contains(c);
    text.split(|c: char| !part(c))
        .map(|word| word.trim_matches(['.', '-']))
        .filter(|word| {
            let lower = word.to_ascii_lowercase();
            let (head, last) = lower.rsplit_once('.').unwrap_or(("", &lower));
            match lower.split_once('@') {
                Some((user, host)) => !user.is_empty() && host.contains('.'),
                None => {
                    MODELS
                        .iter()
                        .any(|model| lower.len() > model.len() && lower.starts_with(model))
                        || !head.is_empty() && (ENDINGS.contains(&last) || DOMAINS.contains(&last))
                }
            }
        })
        .collect()
}

/// Each workflow's file name and text.
fn workflows() -> Vec<(String, String)> {
    let folder = root().join(".github/workflows");
    let read = |path: &PathBuf| fs::read_to_string(path).unwrap_or_default();
    files(&folder)
        .iter()
        .map(|path| (relative(&folder, path), read(path)))
        .collect()
}

/// A workflow file's name in words, as GitHub should list it: `pr-title.yml` is "PR title".
fn spelled(file: &str) -> String {
    let stem = file.strip_suffix(".yml").unwrap_or(file);
    let mut words: Vec<String> = stem.split('-').map(str::to_owned).collect();
    for word in &mut words {
        if word == "ci" || word == "pr" {
            word.make_ascii_uppercase();
        }
    }
    if let Some(first) = words.first_mut().and_then(|word| word.get_mut(..1)) {
        first.make_ascii_uppercase();
    }
    words.join(" ")
}

/// The workflow's own `name:`, the one at the top level.
fn title(text: &str) -> Option<&str> {
    let line = text.lines().find(|line| line.starts_with("name:"))?;
    Some(line["name:".len()..].trim().trim_matches(['"', '\'']))
}

/// Whether GitHub starts a workflow by this name on its own, or only another workflow calls it.
fn starts_alone(name: &str) -> Option<bool> {
    let stem = name.strip_suffix(".yml")?;
    let (head, rest) = stem.split_once('-').unwrap_or((stem, ""));
    let named = !rest.is_empty()
        && rest
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-');
    match head {
        "ci" | "release" if rest.is_empty() => Some(true),
        "pr" if named => Some(true),
        "check" | "build" | "publish" if named => Some(false),
        _ => None,
    }
}

/// The events under a workflow's top-level `on:`.
fn triggers(text: &str) -> Vec<&str> {
    let mut lines = text.lines().skip_while(|line| !line.starts_with("on:"));
    let Some(first) = lines.next() else {
        return Vec::new();
    };
    let inline = first["on:".len()..].trim();
    if !inline.is_empty() {
        let inline = inline.trim_start_matches('[').trim_end_matches(']');
        return inline.split(',').map(str::trim).collect();
    }
    let mut depth = None;
    let mut found = Vec::new();
    for line in lines {
        let words = line.trim_start();
        if words.is_empty() || words.starts_with('#') {
            continue;
        }
        let indent = line.len() - words.len();
        if indent == 0 {
            break;
        }
        if indent == *depth.get_or_insert(indent) {
            found.push(words.split(':').next().unwrap_or(words).trim());
        }
    }
    found
}

/// The home folders in `text` that aren't made up: the line of each, counted from 1, and whose it is.
fn homes(text: &str) -> Vec<(usize, &str)> {
    let mut found = Vec::new();
    for (at, start) in text.match_indices("/Users/") {
        let rest = &text[at + start.len()..];
        let is_name = |letter: char| letter.is_alphanumeric() || "._-".contains(letter);
        let end = rest.find(|letter: char| !is_name(letter));
        let who = &rest[..end.unwrap_or(rest.len())];
        if !who.is_empty() && !HOMES.contains(&who) {
            found.push((text[..at].matches('\n').count() + 1, who));
        }
    }
    found
}

/// The lines of Swift code, counted from 1, that take `#filePath` where a build that goes out has it too.
fn source_paths(code: &str) -> Vec<usize> {
    outside(code, "DEBUG", "#filePath")
}

/// Whether a file of Swift code is, as a whole, for a build with the made-up day.
fn is_whole(code: &str) -> bool {
    let mut lines = code.lines().filter(|line| !line.trim().is_empty());
    lines.next() == Some("#if DEMO") && lines.next_back() == Some("#endif")
}

/// The lines of Swift code, counted from 1, that have `word` where a build takes it that isn't one of `only`.
fn outside(code: &str, only: &str, word: &str) -> Vec<usize> {
    let mut found = Vec::new();
    // For each `#if` around a line, whether only such a build takes what follows.
    let mut around = Vec::new();
    for (at, line) in code.lines().enumerate() {
        let line = line.trim_start();
        if let Some(rest) = line.strip_prefix("#if ") {
            around.push(rest.trim() == only);
        } else if line.starts_with("#else") {
            if let Some(last) = around.last_mut() {
                *last = false;
            }
        } else if line.starts_with("#endif") {
            around.pop();
        } else if line.contains(word) && !line.starts_with("//") && !around.contains(&true) {
            found.push(at + 1);
        }
    }
    found
}
