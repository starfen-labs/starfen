//! Rules about all of Starfen's source that a program can check, one test each. `cargo test` here
//! runs them, and so does CI.

use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
};

/// How many lines a comment may have.
const LONGEST: usize = 2;

/// What may be in `server/` besides Rust and docs in Markdown.
const NOT_RUST: [&str; 4] = [
    // Cargo's and cargo deny's own.
    "Cargo.toml",
    "Cargo.lock",
    "deny.toml",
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
const VERSIONS: [&str; 3] = [
    "server/Cargo.toml",
    "apps/mac/scripts/Info.plist",
    "apps/web/package.json",
];

/// What an app may look for beside itself: the server's program, to start it. Never its sources.
const SERVER: &str = "server/target";

/// Where the web client's pages and their styles are.
const WEB: &str = "apps/web/src";
/// The parts of it whose looks are there for every place.
const SHARED: [&str; 4] = ["app", "design", "talk", "text"];
/// What only has a name with a maker's prefix.
const MAKERS_OWN: [&str; 7] = [
    "-webkit-box-orient",
    "-webkit-font-smoothing",
    "-webkit-line-clamp",
    "-webkit-tap-highlight-color",
    "-webkit-touch-callout",
    "-webkit-user-drag",
    "-moz-osx-font-smoothing",
];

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
fn the_server_and_the_apps_take_nothing_of_each_other() {
    let root = root().canonicalize().expect("the repository");
    let mut taken = Vec::new();
    for (own, other) in [("server", "apps"), ("apps", "server")] {
        let own = root.join(own);
        for path in files(&own) {
            let name = relative(&root, &path);
            let Ok(text) = fs::read_to_string(&path) else {
                continue;
            };
            // Docs may lead a reader to the other side.
            if name.ends_with(".md") {
                continue;
            }
            for (line, way) in ways_into(&text, other) {
                // A folder of its own may have the same name.
                let there = path.with_file_name(way).canonicalize();
                let is_own = there.is_ok_and(|there| there.starts_with(&own));
                let is_program = way.trim_start_matches("../").starts_with(SERVER);
                if !is_own && !is_program {
                    taken.push(format!("{name}:{line}: {way}"));
                }
            }
        }
    }
    assert!(
        taken.is_empty(),
        "The server and the apps only meet at the API. Name none of the other's files:\n{}",
        taken.join("\n")
    );
}

#[test]
fn a_way_into_another_project_is_found() {
    let text = "include_str!(\"../../apps/a/b.css\")\npath = \"../apps\"\n// See `apps/a`.\n\"src/apps/a\" \"./apps/a\" my_apps/a apps\n";
    assert_eq!(
        ways_into(text, "apps"),
        [(1, "../../apps/a/b.css"), (2, "../apps"), (3, "apps/a")]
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
    let view = "// one\nconst a = \"// not one\";\n  {/* two\n  three\n  four */}\n";
    assert_eq!(comments("a.tsx", view), [(1, 1), (3, 3)]);
    assert_eq!(comments("a.css", "/* one\n   two */\n.a {}\n"), [(1, 2)]);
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
    for place in ["server", "apps/mac/Sources", WEB] {
        for path in files(&root.join(place)) {
            let name = relative(&root, &path);
            let is_code = [".rs", ".swift", ".html", ".ts", ".tsx"]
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
        if name.ends_with(".rs") {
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
    let package = "{\n  \"name\": \"a\",\n  \"version\": \"0.2.0\",\n  \"dependencies\": {}\n}";
    assert_eq!(version("apps/web/package.json", package), Some("0.2.0"));
    assert!(is_release("0.2.0") && is_release("12.0.3"));
    assert!(
        !is_release("0.2")
            && !is_release("0.2.0-dev.3")
            && !is_release("v0.2.0")
            && !is_release("0..1")
    );
}

#[test]
fn a_class_has_one_file_that_says_how_it_looks() {
    let mut looks: Vec<(String, String)> = Vec::new();
    let mut twice = Vec::new();
    for (name, css) in on_screen() {
        let own: HashSet<String> = own_looks(&css).into_iter().map(str::to_owned).collect();
        for class in own {
            match looks.iter().find(|(known, _)| *known == class) {
                Some((_, first)) => twice.push(format!(".{class}: {first} and {name}")),
                None => looks.push((class, name.clone())),
            }
        }
    }
    twice.sort();
    assert!(
        twice.is_empty(),
        "Class names count for the whole page, so the second look changes the first. Give one of the two another name:\n{}",
        twice.join("\n")
    );
}

#[test]
fn a_place_takes_no_look_from_another() {
    let web = root().join(WEB);
    let mut homes: Vec<(String, String)> = Vec::new();
    for (name, css) in on_screen() {
        homes.extend(
            own_looks(&css)
                .into_iter()
                .map(|class| (class.to_owned(), name.clone())),
        );
    }
    let mut taken = Vec::new();
    for path in files(&web) {
        let name = relative(&web, &path);
        if !name.ends_with(".tsx") {
            continue;
        }
        let code = fs::read_to_string(&path).unwrap();
        for class in used_classes(&code) {
            let Some((_, home)) = homes.iter().find(|(known, _)| known == class) else {
                continue;
            };
            let from = place(home);
            if !SHARED.contains(&from) && from != place(&name) {
                taken.push(format!("{name}: .{class} of {home}"));
            }
        }
    }
    taken.sort();
    taken.dedup();
    assert!(
        taken.is_empty(),
        "A look that two places share stands in `design/`. If they only happened on the same name, give one of them another:\n{}",
        taken.join("\n")
    );
}

#[test]
fn every_class_and_value_in_use_is_there() {
    let (styles, code) = (styles(), code());
    let mut classes: HashSet<&str> = HashSet::new();
    let mut values: HashSet<&str> = HashSet::new();
    for (_, css) in &styles {
        classes.extend(selectors(css).iter().flat_map(|one| class_names(one)));
        values.extend(set_values(css));
    }
    values.extend(code.iter().flat_map(|(_, text)| set_in_code(text)));
    let mut missing = Vec::new();
    for (name, text) in &code {
        let unknown = used_classes(text)
            .into_iter()
            .filter(|one| !classes.contains(one));
        missing.extend(unknown.map(|one| format!("{name}: the class {one}")));
    }
    for (name, css) in &styles {
        let unknown = used_values(css)
            .into_iter()
            .filter(|one| !values.contains(one));
        missing.extend(unknown.map(|one| format!("{name}: the value {one}")));
    }
    assert!(
        missing.is_empty(),
        "No style file says what these are, so they do nothing. Write them there, or take them out:\n{}",
        missing.join("\n")
    );
}

#[test]
fn a_look_on_hover_waits_for_a_pointer() {
    let mut loose = Vec::new();
    for (name, css) in styles() {
        let found = loose_hovers(&css).into_iter();
        loose.extend(found.map(|one| format!("{name}: {one}")));
    }
    assert!(
        loose.is_empty(),
        "A finger leaves the look on hover behind on what it pressed. Put these into `@media (hover: hover)`:\n{}",
        loose.join("\n")
    );
}

#[test]
fn a_motion_is_told_once() {
    let mut known: Vec<(String, String)> = Vec::new();
    let mut twice = Vec::new();
    for (name, css) in styles() {
        for motion in motions(&css) {
            match known.iter().find(|(one, _)| one == motion) {
                Some((_, first)) => twice.push(format!("{motion}: {first} and {name}")),
                None => known.push((motion.to_owned(), name.clone())),
            }
        }
    }
    assert!(
        twice.is_empty(),
        "The names of @keyframes count for the whole page, so the last one moves everything. Give one of the two another name:\n{}",
        twice.join("\n")
    );
}

#[test]
fn what_comes_in_does_not_hold_on() {
    let styles = styles();
    let ends = |motion: &str| {
        styles.iter().any(|(_, css)| {
            let told = css.split("@keyframes").skip(1);
            told.map(str::trim_start)
                .filter(|rest| word(rest) == motion)
                .any(has_an_end)
        })
    };
    let mut found = Vec::new();
    for (name, css) in &styles {
        for motion in held(css) {
            if !ends(motion) {
                found.push(format!("{name}: {motion}"));
            }
        }
    }
    assert!(
        found.is_empty(),
        "A motion that is over but held (`both`, `forwards`) keeps the glass in it from blurring. Without an end of its own it needs `backwards`:\n{}",
        found.join("\n")
    );
}

#[test]
fn the_build_adds_the_prefixes() {
    let mut found = Vec::new();
    for (name, css) in styles() {
        let told = prefixed(&css).into_iter();
        found.extend(
            told.filter(|one| !MAKERS_OWN.contains(one))
                .map(|one| format!("{name}: {one}")),
        );
    }
    assert!(
        found.is_empty(),
        "Write only the standard name. The build adds what older browsers need, and may drop the standard one if both are there:\n{}",
        found.join("\n")
    );
}

#[test]
fn what_goes_is_drawn_until_it_is_gone() {
    let mut found = Vec::new();
    for (name, css) in styles() {
        let told = nameless_flips(&css).into_iter();
        found.extend(told.map(|one| format!("{name}: {one}")));
    }
    assert!(
        found.is_empty(),
        "The build loses `allow-discrete` here, and what goes is gone at once. Say it in `transition`, right after its property:\n{}",
        found.join("\n")
    );
}

#[test]
fn a_place_comes_once() {
    let mut found = Vec::new();
    for (name, css) in styles() {
        let told = other_ways_in(&css).into_iter();
        found.extend(told.map(|one| format!("{name}: {one}")));
    }
    assert!(
        found.is_empty(),
        "Once this is over, `comes` begins, and the place vanishes and comes a second time. Name `comes` first, and the other motion after it:\n{}",
        found.join("\n")
    );
}

#[test]
fn a_field_is_not_made_small_to_measure_it() {
    let mut found = Vec::new();
    for (name, text) in code() {
        let small = ["\"auto\"", "\"0\"", "\"0px\"", "\"\""];
        let makes = |line: &str| {
            let set = line.split_once(".style.height = ");
            set.is_some_and(|(_, to)| small.contains(&to.trim_end_matches(';')))
        };
        let lines = text.lines().enumerate().filter(|(_, line)| makes(line));
        found.extend(lines.map(|(at, _)| format!("{name}:{}", at + 1)));
    }
    assert!(
        found.is_empty(),
        "While it is small the page around it is shorter, and loses the place it was scrolled to. Take `Tall`:\n{}",
        found.join("\n")
    );
}

#[test]
fn a_registered_value_keeps_its_kind() {
    let styles = styles();
    let kinds: HashMap<&str, &str> = styles.iter().flat_map(|(_, css)| registered(css)).collect();
    let mut found = Vec::new();
    for (name, css) in &styles {
        let told = other_kinds(css, &kinds).into_iter();
        found.extend(told.map(|one| format!("{name}: {one}")));
    }
    assert!(
        found.is_empty(),
        "`@property` gives this value another kind, so what is set here counts for nothing. Name it differently:\n{}",
        found.join("\n")
    );
}

#[test]
fn what_opens_stays_hidden_with_its_page() {
    let mut found = Vec::new();
    for (name, css) in styles() {
        if css.contains("visibility: visible") {
            found.push(name);
        }
    }
    assert!(
        found.is_empty(),
        "`visibility: visible` shows a part of what is hidden as a whole, and the keys still go there. Write `inherit`:\n{}",
        found.join("\n")
    );
}

#[test]
fn what_is_exported_is_used() {
    let code = code();
    let mut told: HashMap<&str, usize> = HashMap::new();
    for name in code.iter().flat_map(|(_, text)| spoken(text)) {
        *told.entry(name).or_default() += 1;
    }
    let called: HashSet<&str> = code.iter().flat_map(|(_, text)| called(text)).collect();
    let mut idle = Vec::new();
    for (name, text) in &code {
        let (own, given) = (spoken(text), exported(text));
        let alone = given.iter().filter(|one| {
            // A type and an object that share a name may only speak of each other.
            let is_pair = given.iter().filter(|other| other == one).count() > 1;
            let within = own.iter().filter(|word| word == one).count();
            told[*one] < 2 || (is_pair && told[*one] == within)
        });
        idle.extend(alone.map(|one| format!("{name}: {one}")));
        let ways = ways(text)
            .into_iter()
            .filter(|(_, way)| !called.contains(way));
        idle.extend(ways.map(|(object, way)| format!("{name}: {object}.{way}")));
    }
    idle.dedup();
    assert!(
        idle.is_empty(),
        "The page uses none of these. Something may be missing that was to use them. If not, take them out:\n{}",
        idle.join("\n")
    );
}

#[test]
fn exports_are_found() {
    let code = "export const at = 1;\nexport async function goes() {}\nexport type Way = {};\nconst own = at;\n  export { x };\n";
    assert_eq!(exported(code), ["at", "goes", "Way"]);
    let object = "export const Way = {\n  all: [1],\n  goes(on: Way): Way {\n    return on;\n  },\n\n  long: (way) => 2,\n};\n";
    assert_eq!(ways(object), [("Way", "goes"), ("Way", "long")]);
    assert_eq!(called("Way.goes(at?.long, own)"), ["goes", "long"]);
    assert_eq!(spoken("at.goes(way_1, $x)"), ["at", "goes", "way_1", "$x"]);
}

#[test]
fn looks_and_their_use_are_found() {
    let css = without_comments(
        "/* .no { } */\n@layer a {\n  .pill,\n  .chip.small {\n    --tall: 2px;\n    color: var(--edge);\n    width: var(--wide, 3px);\n  }\n  .pill:hover .name { top: 0.5rem; }\n}\n",
    );
    assert_eq!(own_looks(&css), ["pill"]);
    let named: Vec<&str> = selectors(&css)
        .iter()
        .flat_map(|one| class_names(one))
        .collect();
    assert_eq!(named, ["pill", "chip", "small", "pill", "name"]);
    assert_eq!(set_values(&css), ["--tall"]);
    assert_eq!(used_values(&css), ["--edge"]);
    let view = "<i className=\"pill one-line\" style={{ \"--at\": 1 }} />";
    assert_eq!(used_classes(view), ["pill", "one-line"]);
    let chosen = "<b className={at === \"end\" ? \"pill lit\" : \"pill\"} title=\"no\">";
    assert_eq!(used_classes(chosen), ["pill", "lit", "pill"]);
    let hovers = "@media (hover: hover) { .a:hover { top: 0; } } @layer b { .c { top: 0; } .d:hover { top: 0; } }";
    assert_eq!(loose_hovers(hovers), [".d:hover"]);
    let moves = "@keyframes comes { from { opacity: 0; } }\n@media (width < 9px) { @keyframes goes-up { } }";
    assert_eq!(motions(moves), ["comes", "goes-up"]);
    assert_eq!(set_in_code(view), ["--at"]);
    assert_eq!(place("files/files.css"), "files");
    let holds = ".a { animation: comes 1s ease both; } .b { animation: goes 1s; animation: turns 2s var(--s) forwards }";
    assert_eq!(held(holds), ["comes", "turns"]);
    let old =
        ".a { user-select: none; -webkit-user-select: none; } .b::-webkit-thumb { --x: -moz-y; }";
    assert_eq!(prefixed(old), ["-webkit-user-select"]);
    let goes = ".a { transition: 1s ease allow-discrete; } .b { transition: top 1s, visibility 1s allow-discrete; }";
    assert_eq!(nameless_flips(goes), ["1s ease allow-discrete"]);
    let ways = ".kept{animation:comes 1s}@media x{.a .kept[b],.c .d{animation:back 1s}}.kept .d{animation:back 1s}";
    assert_eq!(other_ways_in(ways), [".a .kept[b],.c .d"]);
    let kinds = "@property --turn { syntax: \"<angle>\"; inherits: false; }";
    let kinds: HashMap<&str, &str> = registered(kinds).into_iter().collect();
    let sets =
        ".a { --turn: 9px 0; --tall: 2px; } .b { --turn: 1turn } .c { --turn: var(--tall); }";
    assert_eq!(other_kinds(sets, &kinds), ["--turn: 9px 0"]);
    assert!(has_an_end("goes { from { top: 0; } 100% { top: 1px; } }"));
    assert!(!has_an_end("comes { from { top: 0; } } .c { to: 1; }"));
}

/// The repository, with this folder in it.
fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("..")
}

/// The version that a project's own file says: of the package in a `Cargo.toml`, of the app in an
/// `Info.plist`, or of a client in its `package.json`.
fn version<'a>(name: &str, text: &'a str) -> Option<&'a str> {
    if name.ends_with(".json") {
        let after = text.split_once("\"version\": \"")?.1;
        return Some(after.split_once('"')?.0);
    }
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
            "dist",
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

/// The paths in `text` that lead into a folder at the top of the repository: the line of each, counted
/// from 1, and how it's written, such as `../../server/src`.
fn ways_into<'a>(text: &'a str, folder: &str) -> Vec<(usize, &'a str)> {
    let mut found = Vec::new();
    for (at, line) in text.lines().enumerate() {
        for way in line.split(|one: char| !one.is_alphanumeric() && !"/._-".contains(one)) {
            let inside = way.trim_start_matches("../");
            let leads = inside.strip_prefix(folder).is_some_and(|rest| {
                // The folder alone is a path only after `../`. Without that it's a word.
                rest.starts_with('/') || rest.is_empty() && inside != way
            });
            if leads {
                found.push((at + 1, way));
            }
        }
    }
    found
}

/// What begins a comment on a line of its own, and what goes around one of several lines.
fn marks(name: &str, text: &str) -> (&'static [&'static str], &'static [Around]) {
    match name.rsplit('.').next() {
        Some("rs" | "swift") => (&["//"], &[("/*", "*/")]),
        Some("ts" | "tsx" | "js" | "mjs") => (&["//"], &[("/*", "*/"), ("{/*", "*/")]),
        Some("css") => (&[], &[("/*", "*/")]),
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

/// Each style file of the web client, by its name, without its comments.
fn styles() -> Vec<(String, String)> {
    let web = root().join(WEB);
    let all = files(&web).into_iter().filter_map(|path| {
        let name = relative(&web, &path);
        let css = name.ends_with(".css").then(|| fs::read_to_string(&path))?;
        Some((name, without_comments(&css.unwrap())))
    });
    let mut all: Vec<_> = all.collect();
    all.sort();
    all
}

/// The page's code, by the name of each file.
fn code() -> Vec<(String, String)> {
    let web = root().join(WEB);
    let all = files(&web).into_iter().filter_map(|path| {
        let name = relative(&web, &path);
        let is_code = name.ends_with(".ts") || name.ends_with(".tsx");
        is_code.then(|| (name, fs::read_to_string(&path).unwrap()))
    });
    all.collect()
}

/// What a file gives to others: a line that begins with `export` names it.
fn exported(code: &str) -> Vec<&str> {
    let told = code.lines().filter_map(|line| line.strip_prefix("export "));
    let named = told.filter_map(|rest| {
        let rest = rest.strip_prefix("async ").unwrap_or(rest);
        let (kind, name) = rest.split_once(' ')?;
        let kinds = ["const", "let", "function", "class", "type", "interface"];
        kinds.contains(&kind).then(|| word(name))
    });
    named.filter(|name| !name.is_empty()).collect()
}

/// What the objects that a file gives to others can do: each object, and each of its functions.
fn ways(code: &str) -> Vec<(&str, &str)> {
    let mut all = Vec::new();
    let mut object = None;
    for line in code.lines() {
        if let Some(rest) = line.strip_prefix("export const ") {
            object = line.ends_with(" = {").then(|| word(rest));
        } else if line.starts_with('}') {
            object = None;
        }
        let (Some(object), Some(rest)) = (object, line.strip_prefix("  ")) else {
            continue;
        };
        let rest = rest.strip_prefix("async ").unwrap_or(rest);
        let way = word(rest);
        let after = &rest[way.len()..];
        if !way.is_empty()
            && ["(", "<", ": ("]
                .iter()
                .any(|begin| after.starts_with(begin))
        {
            all.push((object, way));
        }
    }
    all
}

/// The names that come after a dot, as the functions of an object do where they are called.
fn called(code: &str) -> Vec<&str> {
    let after = code.split('.').skip(1).map(word);
    after.filter(|name| !name.is_empty()).collect()
}

/// All the names and words in it, one by one.
fn spoken(code: &str) -> Vec<&str> {
    let all = code.split(|c: char| !(c.is_ascii_alphanumeric() || c == '_' || c == '$'));
    all.filter(|one| !one.is_empty()).collect()
}

/// The same without what is told of paper: that is told of every part in one place.
fn on_screen() -> impl Iterator<Item = (String, String)> {
    styles()
        .into_iter()
        .filter(|(name, _)| !name.ends_with("/print.css"))
}

/// CSS without what is said in it.
fn without_comments(css: &str) -> String {
    let mut parts = css.split("/*");
    let first = parts.next().unwrap_or_default().to_owned();
    parts.fold(first, |all, part| {
        all + part.split_once("*/").map_or("", |(_, after)| after)
    })
}

/// What stands before each `{`, one by one.
fn selectors(css: &str) -> Vec<&str> {
    let heads = css
        .split('{')
        .filter_map(|part| part.rsplit(['}', ';']).next());
    heads
        .flat_map(|head| head.split(','))
        .map(str::trim)
        .collect()
}

/// Each class in a selector: `.pill:hover .name` has two.
fn class_names(selector: &str) -> Vec<&str> {
    let after = selector.split('.').skip(1);
    after
        .map(word)
        .filter(|name| name.starts_with(|first: char| first.is_ascii_alphabetic()))
        .collect()
}

/// The classes that get their look by their own name alone, such as `.pill {`.
fn own_looks(css: &str) -> Vec<&str> {
    let alone = selectors(css)
        .into_iter()
        .filter_map(|one| one.strip_prefix('.'));
    alone.filter(|name| word(name) == *name).collect()
}

/// The part of the web client that a file belongs to: `files/files.css` is of `files`.
fn place(name: &str) -> &str {
    name.split('/').next().unwrap_or_default()
}

/// The looks on hover that don't wait for a pointer.
fn loose_hovers(css: &str) -> Vec<&str> {
    let mut around: Vec<&str> = Vec::new();
    let mut loose = Vec::new();
    let mut rest = css;
    while let Some(at) = rest.find(['{', '}', ';']) {
        let head = rest[..at].trim();
        if rest[at..].starts_with('{') {
            let waits = around.iter().any(|one| one.contains("(hover: hover)"));
            if head.contains(":hover") && !waits {
                loose.push(head);
            }
            around.push(head);
        } else if rest[at..].starts_with('}') {
            around.pop();
        }
        rest = &rest[at + 1..];
    }
    loose
}

/// The names of the motions that CSS tells, such as `@keyframes comes`.
fn motions(css: &str) -> Vec<&str> {
    let after = css.split("@keyframes").skip(1);
    after.map(|rest| word(rest.trim_start())).collect()
}

/// The motions that go on holding what they moved after they are over.
fn held(css: &str) -> Vec<&str> {
    let uses = css.split("animation:").skip(1);
    uses.map(|rest| rest.split([';', '}']).next().unwrap_or(rest))
        .filter(|told| {
            told.split_whitespace()
                .any(|part| part == "both" || part == "forwards")
        })
        .map(|told| word(told.trim_start()))
        .collect()
}

/// Whether a motion, told from its name on, says where it ends and not only where it comes from.
fn has_an_end(told: &str) -> bool {
    let mut depth = 0;
    let mut start = 0;
    for (at, sign) in told.char_indices() {
        match sign {
            '{' => {
                let step = told[start..at].trim();
                if depth == 1
                    && step
                        .split(',')
                        .any(|one| matches!(one.trim(), "to" | "100%"))
                {
                    return true;
                }
                depth += 1;
                start = at + 1;
            }
            '}' => {
                depth -= 1;
                start = at + 1;
                if depth == 0 {
                    return false;
                }
            }
            _ => {}
        }
    }
    false
}

/// The properties that are set by a name with a maker's prefix.
fn prefixed(css: &str) -> Vec<&str> {
    let lines = css.split([';', '{', '}']).map(str::trim);
    lines
        .filter(|line| line.starts_with("-webkit-") || line.starts_with("-moz-"))
        .filter_map(|line| line.split_once(':'))
        .map(|(name, _)| name.trim())
        .collect()
}

/// The transitions of what has nothing between, such as `visibility`, that don't say right there of what they are.
fn nameless_flips(css: &str) -> Vec<&str> {
    let parts = css.split([';', '{', '}', ',']).map(str::trim);
    parts
        .map(|part| part.trim_start_matches("transition:").trim())
        .filter(|part| part.contains("allow-discrete"))
        .filter(|part| {
            let first = part.split_whitespace().next().unwrap_or(part);
            let is_time =
                first.starts_with(|sign: char| sign.is_ascii_digit()) && first.ends_with('s');
            is_time || first.starts_with("transition-behavior")
        })
        .collect()
}

/// The rules that have a place come into sight in another way, and not in its own first.
fn other_ways_in(css: &str) -> Vec<&str> {
    let rules = css.split('}').filter_map(|rule| rule.rsplit_once('{'));
    rules
        .filter_map(|(head, told)| {
            let head = head.rsplit(['{', ';']).next()?.trim();
            let mut about = head
                .split(',')
                .filter_map(|one| one.split_whitespace().last());
            let motion = word(told.split("animation:").nth(1)?.trim_start());
            let comes_once = matches!(motion, "comes" | "none");
            let is_there = |one: &str| one.contains(".kept") && !one.contains(".kept[inert]");
            (about.any(is_there) && !comes_once).then_some(head)
        })
        .collect()
}

/// The values that `@property` gives a kind, such as `<angle>`.
fn registered(css: &str) -> Vec<(&str, &str)> {
    let told = css.split("@property ").skip(1);
    told.filter_map(|one| {
        let (name, rest) = one.split_once('{')?;
        let kind = rest.split_once("syntax: \"")?.1.split_once('"')?.0;
        Some((name.trim(), kind))
    })
    .collect()
}

/// What sets a value of a kind to something else.
fn other_kinds<'a>(css: &'a str, kinds: &HashMap<&str, &str>) -> Vec<&'a str> {
    let lines = css.split([';', '{', '}']).map(str::trim);
    lines
        .filter(|line| {
            let Some((name, value)) = line.split_once(':') else {
                return false;
            };
            let units: &[&str] = match kinds.get(name.trim()) {
                Some(&"<angle>") => &["deg", "turn", "rad"],
                Some(&"<length>") => &["px", "rem", "em", "0"],
                Some(&"<percentage>") => &["%"],
                Some(&"<number>") => &["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"],
                _ => return false,
            };
            let value = value.trim();
            let is_worked_out =
                value.starts_with("var(") || value.starts_with("calc(") || value == "inherit";
            !is_worked_out && (value.contains(' ') || !units.iter().any(|one| value.ends_with(one)))
        })
        .collect()
}

/// The values that CSS sets, such as `--tall: 2px`.
fn set_values(css: &str) -> Vec<&str> {
    let lines = css.split([';', '{', '}']).map(str::trim);
    lines
        .filter(|line| line.starts_with("--"))
        .filter_map(|line| line.split_once(':'))
        .map(|(name, _)| name.trim())
        .collect()
}

/// The values that CSS takes without another one in case they aren't set.
fn used_values(css: &str) -> Vec<&str> {
    let after = css.split("var(").skip(1);
    after
        .filter(|rest| rest[word(rest).len()..].starts_with(')'))
        .map(word)
        .collect()
}

/// The classes that a view names, in so many words or in the choices of an expression.
fn used_classes(code: &str) -> Vec<&str> {
    let named = code.split("className=").skip(1).flat_map(|rest| {
        if rest.starts_with('{') {
            choices(braced(rest))
        } else {
            rest.split('"').skip(1).take(1).collect()
        }
    });
    named.flat_map(str::split_whitespace).collect()
}

/// What stands between a `{` and the `}` that belongs to it.
fn braced(rest: &str) -> &str {
    let mut depth = 0;
    let end = rest.char_indices().find(|(_, one)| {
        match one {
            '{' => depth += 1,
            '}' => depth -= 1,
            _ => {}
        }
        depth == 0
    });
    &rest[..end.map_or(rest.len(), |(at, _)| at)]
}

/// The texts in an expression, apart from those that something is only compared with.
fn choices(code: &str) -> Vec<&str> {
    let parts: Vec<&str> = code.split('"').collect();
    let (pairs, _) = parts.as_chunks::<2>();
    pairs
        .iter()
        .filter(|[before, _]| !before.trim_end().ends_with('='))
        .map(|[_, text]| *text)
        .collect()
}

/// The values that code sets, such as `{ "--at": 1 }`.
fn set_in_code(code: &str) -> Vec<&str> {
    let after = code.split('"').filter(|text| text.starts_with("--"));
    after.filter(|name| word(name) == *name).collect()
}

/// The letters, digits, `-` and `_` that something begins with.
fn word(text: &str) -> &str {
    let end = text.find(|c: char| !(c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    &text[..end.unwrap_or(text.len())]
}
